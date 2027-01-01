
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
    1. Capture procedure execution start time.
    2. Extract and standardize seller records from Bronze.
    3. Build a distinct reference list of Bronze city values.
    4. Clean email-like and combined city values.
    5. Validate seller IDs, ZIP codes, states and city lengths.
    6. Calculate attribute completeness for each seller record.
    7. Rank duplicate seller IDs based on validity and completeness.
    8. Separate valid and rejected seller records.
    9. Calculate total, valid, rejected and duplicate record counts.
   10. Perform a full refresh of Silver and rejects tables.
   11. Calculate execution duration and display summary.

Validation Rules:
    - seller_id must be a valid 32-character hexadecimal ID.
    - seller_zip_code_prefix must contain exactly 5 numeric characters.
    - seller_state must contain exactly 2 uppercase alphabetic characters.
    - seller_city must not exceed 100 characters.
    - Invalid and missing required attributes are rejected.

Business Rules:
    - Email-like city values are converted to NULL.
    - Combined city values are matched against distinct Bronze city values.
    - The longest matching city name is selected.
    - Unmatched combined city values are converted to NULL.
    - Standalone city values are preserved.
    - Valid records are prioritized over invalid records.
    - More complete records receive higher priority.
    - Ties are resolved using staging order.

Error Handling:
    - XACT_ABORT ensures transaction safety.
    - TRY...CATCH handles errors.
    - THROW returns the original error to the caller.

Load Strategy:
    Full Refresh: silver.sellers
    Full Refresh: silver.sellers_rejects

===============================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_sellers
AS
BEGIN

    SET NOCOUNT ON;
    SET XACT_ABORT ON;


    -- =========================================================================
    -- 1. DECLARE EXECUTION VARIABLES
    -- =========================================================================

    DECLARE @start_time DATETIME2(3) = SYSDATETIME();
    DECLARE @end_time DATETIME2(3);

    DECLARE @duration_seconds BIGINT;
    DECLARE @duration_ms BIGINT;

    DECLARE @total_records BIGINT = 0;
    DECLARE @valid_records BIGINT = 0;
    DECLARE @rejected_records BIGINT = 0;
    DECLARE @duplicate_records BIGINT = 0;


    BEGIN TRY


        /*
        -----------------------------------------------------------------------
        STEP 1: EXTRACT AND STANDARDIZE BRONZE DATA
        -----------------------------------------------------------------------
        Extract seller records and standardize identifiers,
        ZIP codes, city values and state values.
        */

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


        /*
        -----------------------------------------------------------------------
        STEP 2: CLEAN AND VALIDATE SELLER RECORDS
        -----------------------------------------------------------------------
        Processing includes:

            - Build a reference list of distinct Bronze city values.
            - Identify and clean combined city values.
            - Calculate attribute completeness.
            - Validate seller attributes.
            - Rank duplicate seller IDs.
        */

        DROP TABLE IF EXISTS #validated_sellers;

        ;WITH city_reference AS
        (
            /*
            Build distinct city reference values.

            Exclude email-like and combined city values from
            the reference list.
            */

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
            /*
            Clean seller city values.

            Combined values are matched against the reference list.
            The longest matching city name is selected.
            */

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

                    AND SUBSTRING(
                        s.seller_city,
                        LEN(r.city_name) + 1,
                        1
                    ) IN ('/', '\', ',', '@')

                ORDER BY LEN(r.city_name) DESC

            ) matched
        ),

        evaluated_sellers AS
        (
            /*
            Calculate attribute completeness and validate seller records.
            */

            SELECT
                p.*,

                -- Calculate attribute completeness
                (
                    CASE
                        WHEN p.seller_zip_code_prefix IS NOT NULL
                            THEN 1 ELSE 0
                    END
                    +
                    CASE
                        WHEN p.seller_city IS NOT NULL
                            THEN 1 ELSE 0
                    END
                    +
                    CASE
                        WHEN p.seller_state IS NOT NULL
                            THEN 1 ELSE 0
                    END
                ) AS attribute_completeness,

                -- Validate seller attributes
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

                -- Generate rejection reasons
                CONCAT_WS(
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
            /*
            Rank duplicate seller IDs.

            Priority:
                1. Valid records.
                2. Higher attribute completeness.
                3. Lower source_row_id.
            */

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


        /*
        -----------------------------------------------------------------------
        STEP 3: SEPARATE VALID AND REJECTED SELLER RECORDS
        -----------------------------------------------------------------------
        Valid records:
            - Pass all validation rules.
            - Have duplicate_rank = 1.

        Rejected records:
            - Fail one or more validation rules.
            - Are duplicate records that were not selected.
        */

        DROP TABLE IF EXISTS #valid_sellers;
        DROP TABLE IF EXISTS #rejected_sellers;


        -- Extract valid seller records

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


        -- Extract rejected seller records

        SELECT
            seller_id,
            seller_zip_code_prefix,
            seller_city,
            seller_state,

            CASE
                WHEN duplicate_rank > 1
                    THEN CONCAT(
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


        /*
        -----------------------------------------------------------------------
        STEP 4: CAPTURE VALIDATION STATISTICS
        -----------------------------------------------------------------------
        Calculate total, valid, rejected and duplicate record counts.
        */

        SELECT
            @total_records = COUNT_BIG(*)
        FROM #staged_sellers;

        SELECT
            @valid_records = COUNT_BIG(*)
        FROM #valid_sellers;

        SELECT
            @rejected_records = COUNT_BIG(*)
        FROM #rejected_sellers;

        SELECT
            @duplicate_records = COUNT_BIG(*)
        FROM #validated_sellers
        WHERE duplicate_rank > 1;


        /*
        -----------------------------------------------------------------------
        STEP 5: LOAD VALID AND REJECTED RECORDS
        -----------------------------------------------------------------------
        Perform a full refresh of both Silver tables.

        Both operations are handled within the same transaction.
        */

        BEGIN TRANSACTION;


        -- Full refresh of Silver sellers

        TRUNCATE TABLE silver.sellers;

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


        -- Full refresh of rejected seller records

        TRUNCATE TABLE silver.sellers_rejects;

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


        /*
        -----------------------------------------------------------------------
        STEP 6: COMMIT TRANSACTION
        -----------------------------------------------------------------------
        Commit all changes after successful processing.
        */

        COMMIT TRANSACTION;


        /*
        -----------------------------------------------------------------------
        STEP 7: CLEAN UP TEMPORARY TABLES
        -----------------------------------------------------------------------
        Remove temporary staging and validation tables.
        */

        DROP TABLE IF EXISTS #rejected_sellers;
        DROP TABLE IF EXISTS #valid_sellers;
        DROP TABLE IF EXISTS #validated_sellers;
        DROP TABLE IF EXISTS #staged_sellers;


        /*
        -----------------------------------------------------------------------
        STEP 8: EXECUTION SUMMARY
        -----------------------------------------------------------------------
        */

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        PRINT '=============================================================';
        PRINT 'SILVER SELLERS LOAD COMPLETED SUCCESSFULLY';
        PRINT '=============================================================';

        PRINT 'Total Records       : ' + CAST(@total_records AS VARCHAR(20));
        PRINT 'Inserted Records    : ' + CAST(@valid_records AS VARCHAR(20));
        PRINT 'Rejected Records    : ' + CAST(@rejected_records AS VARCHAR(20));
        PRINT 'Duplicate Records   : ' + CAST(@duplicate_records AS VARCHAR(20));

        PRINT '-------------------------------------------------------------';

        PRINT 'Start Time          : ' + CONVERT(VARCHAR(23), @start_time, 121);
        PRINT 'End Time            : ' + CONVERT(VARCHAR(23), @end_time, 121);

        PRINT 'Duration (Seconds)  : ' + CAST(@duration_seconds AS VARCHAR(20));
        PRINT 'Duration (ms)       : ' + CAST(@duration_ms AS VARCHAR(20));

        PRINT '=============================================================';


    END TRY
    BEGIN CATCH

        /*
        -----------------------------------------------------------------------
        ERROR HANDLING
        -----------------------------------------------------------------------
        */

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;


        DROP TABLE IF EXISTS #rejected_sellers;
        DROP TABLE IF EXISTS #valid_sellers;
        DROP TABLE IF EXISTS #validated_sellers;
        DROP TABLE IF EXISTS #staged_sellers;


        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        PRINT '=============================================================';
        PRINT 'SILVER SELLERS LOAD FAILED';
        PRINT '=============================================================';

        PRINT 'Error Message       : ' + ERROR_MESSAGE();
        PRINT 'Error Number        : ' + CAST(ERROR_NUMBER() AS VARCHAR(20));
        PRINT 'Error Line          : ' + CAST(ERROR_LINE() AS VARCHAR(20));

        PRINT 'Start Time          : ' + CONVERT(VARCHAR(23), @start_time, 121);
        PRINT 'End Time            : ' + CONVERT(VARCHAR(23), @end_time, 121);

        PRINT 'Duration (Seconds)  : ' + CAST(@duration_seconds AS VARCHAR(20));
        PRINT 'Duration (ms)       : ' + CAST(@duration_ms AS VARCHAR(20));

        PRINT '=============================================================';

        THROW;

    END CATCH;

END;
GO
