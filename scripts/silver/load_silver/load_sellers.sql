/*
===============================================================================
Stored Procedure: silver.load_sellers
===============================================================================

Purpose:
    Load cleansed and validated seller records from Bronze into Silver.

Source:
    bronze.sellers

Targets:
    silver.sellers
    silver.sellers_rejects

Processing:
    1. Extract and standardize seller records from Bronze.
    2. Clean seller city values using distinct Bronze city values as reference.
    3. Validate seller IDs, ZIP codes, states, and city lengths.
    4. Calculate attribute completeness for each seller record.
    5. Rank duplicate seller IDs based on validity and attribute completeness.
    6. Separate valid and rejected seller records.
    7. Load the selected records into Silver and rejected records into the
       rejects table.
    8. Capture execution statistics and duration.

Duplicate Handling:
    - Duplicate records are identified using seller_id.
    - Valid records are prioritized over invalid records.
    - Records with more complete attributes receive higher priority.
    - source_row_id is used as the final deterministic tie-breaker.
    - Only the highest-ranked record is retained.

City Cleaning:
    - Email-like city values are converted to NULL.
    - Combined city values are matched against distinct Bronze city values.
    - The longest matching city name is selected.
    - Unmatched combined values are converted to NULL.
    - Standalone city values are preserved.

Load Strategy:
    Full refresh of Silver and rejects tables.

===============================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_sellers
AS
BEGIN

    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE
        @start_time        DATETIME2(3),
        @end_time          DATETIME2(3),
        @duration_seconds  INT,
        @duration_ms       BIGINT,

        @total_records     INT,
        @inserted_records  INT,
        @rejected_records  INT,
        @duplicate_records INT;

    BEGIN TRY

        PRINT '================================================';
        PRINT 'Loading Silver Layer: Sellers';
        PRINT '================================================';

        SET @start_time = SYSDATETIME();


        /*==============================================================
          STEP 1: Extract and standardize Bronze records
        ==============================================================*/

        DROP TABLE IF EXISTS #staged_sellers;

        SELECT
            IDENTITY(INT, 1, 1) AS source_row_id,
            NULLIF(TRIM(seller_id), '') AS seller_id,
            NULLIF(TRIM(seller_zip_code_prefix), '')
                AS seller_zip_code_prefix,
            NULLIF(TRIM(seller_city), '') AS seller_city,
            NULLIF(TRIM(seller_state), '') AS seller_state
        INTO #staged_sellers
        FROM bronze.sellers;


        /*==============================================================
          STEP 2: Clean and validate seller records
        ==============================================================*/

        DROP TABLE IF EXISTS #validated_sellers;

        ;WITH city_reference AS
        (
            SELECT DISTINCT
                TRIM(seller_city) AS city_name
            FROM bronze.sellers
            WHERE
                NULLIF(TRIM(seller_city), '') IS NOT NULL
                AND TRIM(seller_city) NOT LIKE '%@%'
                AND TRIM(seller_city) NOT LIKE '%/%'
                AND TRIM(seller_city) NOT LIKE '%\%'
                AND TRIM(seller_city) NOT LIKE '%,%'
                AND TRIM(seller_city) LIKE '%[^0-9]%'
        ),

        parsed_sellers AS
        (
            SELECT
                s.source_row_id,
                s.seller_id,
                s.seller_zip_code_prefix,

                CASE
                    WHEN s.seller_city IS NULL
                        THEN NULL

                    WHEN s.seller_city LIKE '%_@_%._%'
                        THEN NULL

                    WHEN s.seller_city LIKE '%/%'
                      OR s.seller_city LIKE '%\%'
                      OR s.seller_city LIKE '%,%'
                      OR s.seller_city LIKE '%@%'
                        THEN matched.city_name

                    ELSE s.seller_city
                END AS seller_city,

                s.seller_state

            FROM #staged_sellers s

            OUTER APPLY
            (
                SELECT TOP (1)
                    r.city_name
                FROM city_reference r
                WHERE
                    s.seller_city COLLATE Latin1_General_100_CI_AS
                        LIKE r.city_name COLLATE Latin1_General_100_CI_AS + '%'

                    AND SUBSTRING
                    (
                        s.seller_city,
                        LEN(r.city_name) + 1,
                        1
                    ) IN ('/', '\', ',', '@')

                ORDER BY LEN(r.city_name) DESC

            ) matched
        ),

        evaluated_sellers AS
        (
            SELECT
                p.*,

                /* Attribute completeness */
                (
                    CASE WHEN p.seller_zip_code_prefix IS NOT NULL
                        THEN 1 ELSE 0 END
                    +
                    CASE WHEN p.seller_city IS NOT NULL
                        THEN 1 ELSE 0 END
                    +
                    CASE WHEN p.seller_state IS NOT NULL
                        THEN 1 ELSE 0 END
                ) AS attribute_completeness,

                /* Validation result */
                CASE
                    WHEN
                        p.seller_id IS NULL
                        OR LEN(p.seller_id) <> 32
                        OR p.seller_id COLLATE Latin1_General_100_BIN2
                            LIKE '%[^0-9a-f]%'

                        OR p.seller_zip_code_prefix IS NULL
                        OR LEN(p.seller_zip_code_prefix) <> 5
                        OR p.seller_zip_code_prefix
                            COLLATE Latin1_General_100_BIN2
                            LIKE '%[^0-9]%'

                        OR p.seller_state IS NULL
                        OR LEN(p.seller_state) <> 2
                        OR p.seller_state
                            COLLATE Latin1_General_100_BIN2
                            LIKE '%[^A-Z]%'

                        OR LEN(p.seller_city) > 100

                        THEN 0
                    ELSE 1
                END AS is_valid,

                /* Rejection reasons */
                CONCAT_WS
                (
                    '; ',

                    CASE
                        WHEN p.seller_id IS NULL
                            THEN 'Missing seller_id'
                        WHEN LEN(p.seller_id) <> 32
                          OR p.seller_id COLLATE Latin1_General_100_BIN2
                             LIKE '%[^0-9a-f]%'
                            THEN 'Invalid seller_id'
                    END,

                    CASE
                        WHEN p.seller_zip_code_prefix IS NULL
                            THEN 'Missing seller_zip_code_prefix'
                        WHEN LEN(p.seller_zip_code_prefix) <> 5
                          OR p.seller_zip_code_prefix
                             COLLATE Latin1_General_100_BIN2
                             LIKE '%[^0-9]%'
                            THEN 'Invalid seller_zip_code_prefix'
                    END,

                    CASE
                        WHEN p.seller_state IS NULL
                            THEN 'Missing seller_state'
                        WHEN LEN(p.seller_state) <> 2
                          OR p.seller_state
                             COLLATE Latin1_General_100_BIN2
                             LIKE '%[^A-Z]%'
                            THEN 'Invalid seller_state'
                    END,

                    CASE
                        WHEN LEN(p.seller_city) > 100
                            THEN 'seller_city exceeds maximum length'
                    END
                ) AS rejection_reason

            FROM parsed_sellers p
        ),

        ranked_sellers AS
        (
            SELECT
                e.*,

                ROW_NUMBER() OVER
                (
                    PARTITION BY
                        CASE
                            WHEN e.seller_id IS NOT NULL
                             AND LEN(e.seller_id) = 32
                             AND e.seller_id
                                 COLLATE Latin1_General_100_BIN2
                                 NOT LIKE '%[^0-9a-f]%'
                                THEN e.seller_id
                                     COLLATE Latin1_General_100_BIN2
                            ELSE NULL
                        END,

                        CASE
                            WHEN e.seller_id IS NULL
                              OR LEN(e.seller_id) <> 32
                              OR e.seller_id
                                 COLLATE Latin1_General_100_BIN2
                                 LIKE '%[^0-9a-f]%'
                                THEN e.source_row_id
                            ELSE NULL
                        END

                    ORDER BY
                        e.is_valid DESC,
                        e.attribute_completeness DESC,
                        e.source_row_id ASC

                ) AS duplicate_rank

            FROM evaluated_sellers e
        )

        SELECT
            source_row_id,
            seller_id,
            seller_zip_code_prefix,
            seller_city,
            seller_state,
            attribute_completeness,
            is_valid,
            rejection_reason,
            duplicate_rank
        INTO #validated_sellers
        FROM ranked_sellers;


        /*==============================================================
          STEP 3: Separate valid and rejected seller records
        ==============================================================*/

        DROP TABLE IF EXISTS #valid_sellers;

        SELECT
            seller_id,
            seller_zip_code_prefix,
            seller_city,
            seller_state
        INTO #valid_sellers
        FROM #validated_sellers
        WHERE
            is_valid = 1
            AND duplicate_rank = 1;


        DROP TABLE IF EXISTS #rejected_sellers;

        SELECT
            seller_id,
            seller_zip_code_prefix,
            seller_city,
            seller_state,

            CASE
                WHEN duplicate_rank > 1
                    THEN CONCAT
                    (
                        NULLIF(rejection_reason, ''),
                        CASE
                            WHEN rejection_reason IS NOT NULL
                                THEN '; '
                            ELSE ''
                        END,
                        'Duplicate seller_id: record not selected'
                    )
                ELSE rejection_reason
            END AS rejection_reason

        INTO #rejected_sellers

        FROM #validated_sellers

        WHERE
            is_valid = 0
            OR duplicate_rank > 1;


        /*==============================================================
          STEP 4: Calculate execution statistics
        ==============================================================*/

        SELECT
            @total_records = COUNT(*)
        FROM #staged_sellers;

        SELECT
            @inserted_records = COUNT(*)
        FROM #valid_sellers;

        SELECT
            @rejected_records = COUNT(*)
        FROM #rejected_sellers;

        SELECT
            @duplicate_records = COUNT(*)
        FROM #validated_sellers
        WHERE duplicate_rank > 1;


        /*==============================================================
          STEP 5: Load Silver and rejected records
        ==============================================================*/

        BEGIN TRANSACTION;

            /* Full refresh */
            TRUNCATE TABLE silver.sellers;
            TRUNCATE TABLE silver.sellers_rejects;


            /* Insert valid seller records */
            INSERT INTO silver.sellers
            (
                seller_id,
                seller_zip_code_prefix,
                seller_city,
                seller_state
            )
            SELECT
                seller_id,
                seller_zip_code_prefix,
                seller_city,
                seller_state
            FROM #valid_sellers;


            /* Insert rejected seller records */
            INSERT INTO silver.sellers_rejects
            (
                seller_id,
                seller_zip_code_prefix,
                seller_city,
                seller_state,
                rejection_reason
            )
            SELECT
                seller_id,
                seller_zip_code_prefix,
                seller_city,
                seller_state,
                rejection_reason
            FROM #rejected_sellers;


        COMMIT TRANSACTION;


        /*==============================================================
          STEP 6: Execution summary
        ==============================================================*/

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        PRINT '================================================';
        PRINT 'Sellers Load Completed Successfully';
        PRINT '================================================';

        PRINT 'Total Records      : ' + CAST(@total_records AS VARCHAR(20));
        PRINT 'Inserted Records   : ' + CAST(@inserted_records AS VARCHAR(20));
        PRINT 'Rejected Records   : ' + CAST(@rejected_records AS VARCHAR(20));
        PRINT 'Duplicate Records  : ' + CAST(@duplicate_records AS VARCHAR(20));

        PRINT '------------------------------------------------';

        PRINT 'Start Time         : ' + CONVERT(VARCHAR(30), @start_time, 121);
        PRINT 'End Time           : ' + CONVERT(VARCHAR(30), @end_time, 121);
        PRINT 'Duration (Seconds) : ' + CAST(@duration_seconds AS VARCHAR(20));
        PRINT 'Duration (ms)      : ' + CAST(@duration_ms AS VARCHAR(20));

        PRINT '================================================';


        /*==============================================================
          STEP 7: Clean up temporary tables
        ==============================================================*/

        DROP TABLE IF EXISTS #rejected_sellers;
        DROP TABLE IF EXISTS #valid_sellers;
        DROP TABLE IF EXISTS #validated_sellers;
        DROP TABLE IF EXISTS #staged_sellers;

    END TRY

    BEGIN CATCH

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        DROP TABLE IF EXISTS #rejected_sellers;
        DROP TABLE IF EXISTS #valid_sellers;
        DROP TABLE IF EXISTS #validated_sellers;
        DROP TABLE IF EXISTS #staged_sellers;

        PRINT '================================================';
        PRINT 'ERROR OCCURRED WHILE LOADING SELLERS';
        PRINT '================================================';

        PRINT 'Error Number  : ' + CAST(ERROR_NUMBER() AS VARCHAR(20));
        PRINT 'Error Line    : ' + CAST(ERROR_LINE() AS VARCHAR(20));
        PRINT 'Error Message : ' + ERROR_MESSAGE();

        THROW;

    END CATCH;

END;
GO

