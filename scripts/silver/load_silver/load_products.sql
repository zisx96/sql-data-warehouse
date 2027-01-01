/*
===============================================================================
Stored Procedure: silver.load_products
===============================================================================

Purpose:
    Load cleansed and validated product records from Bronze into Silver.

Source:
    bronze.products

Targets:
    silver.products
    silver.products_rejects

Processing:
    1. Capture procedure execution start time.
    2. Extract raw product records from Bronze.
    3. Preserve original source values for rejected records.
    4. Normalize empty strings into NULL values.
    5. Convert numeric attributes using TRY_CONVERT.
    6. Validate product IDs, categories, and numeric attributes.
    7. Identify duplicate product IDs.
    8. Rank duplicate records based on validity and attribute completeness.
    9. Separate valid and rejected records.
    10. Capture validation statistics.
    11. Perform a full refresh of silver.products.
    12. Perform a full refresh of silver.products_rejects.
    13. Commit transaction and display execution statistics.

Validation Rules:
    - product_id must be a valid 32-character hexadecimal ID.
    - Product category must not exceed 100 characters.
    - Numeric attributes must be convertible to INT when provided.
    - Product name length, description length, and photo quantity
      must be positive when provided.
    - Product weight cannot be negative.
    - Product dimensions must be positive when provided.
    - Duplicate product IDs are resolved using attribute completeness.

Business Rules:
    - Missing optional product attributes are retained as NULL.
    - Zero product weight is allowed.
    - Valid duplicate records are prioritized over invalid records.
    - Duplicate records are ranked by attribute completeness.
    - Ties are resolved using staging order.
    - Bronze records are never modified.

Error Handling:
    - XACT_ABORT ensures transaction safety.
    - TRY...CATCH handles errors.
    - THROW returns the original error to the caller.

Load Strategy:
    Full Refresh: silver.products
    Full Refresh: silver.products_rejects

===============================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_products
AS
BEGIN

    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- Variables for execution time tracking
    DECLARE @start_time DATETIME2(3);
    DECLARE @end_time DATETIME2(3);
    DECLARE @duration_seconds INT;
    DECLARE @duration_ms BIGINT;

    -- Variables for load statistics
    DECLARE @total_records INT = 0;
    DECLARE @valid_records INT = 0;
    DECLARE @rejected_records INT = 0;

    -- Capture procedure execution start time
    SET @start_time = SYSDATETIME();

    BEGIN TRY

        -- Start transaction to ensure atomic loading
        BEGIN TRANSACTION;


        /*
        -----------------------------------------------------------------------
        STEP 1: EXTRACT RAW RECORDS FROM BRONZE
        -----------------------------------------------------------------------
        Extract product records while generating a staging row identifier.

        source_row_id:
            Used to distinguish records with invalid product IDs and
            provide deterministic duplicate ranking within this staging run.
        */

        DROP TABLE IF EXISTS #Source;

        SELECT
            IDENTITY(BIGINT, 1, 1) AS source_row_id,

            product_id,
            product_category_name,

            product_name_lenght,
            product_description_lenght,
            product_photos_qty,

            product_weight_g,
            product_length_cm,
            product_height_cm,
            product_width_cm

        INTO #Source
        FROM bronze.products;


        /*
        -----------------------------------------------------------------------
        STEP 2: NORMALIZE AND CONVERT PRODUCT ATTRIBUTES
        -----------------------------------------------------------------------
        Preserve original source values for rejection traceability.

        Transformations:
            - TRIM(): Remove leading and trailing spaces.
            - NULLIF(): Convert empty strings into NULL.
            - TRY_CONVERT(): Safely convert numeric attributes into INT.
        */

        DROP TABLE IF EXISTS #Parsed;

        SELECT
            source_row_id,

            -- Preserve original Bronze values
            product_id AS raw_product_id,
            product_category_name AS raw_product_category_name,

            product_name_lenght AS raw_product_name_lenght,
            product_description_lenght AS raw_product_description_lenght,
            product_photos_qty AS raw_product_photos_qty,

            product_weight_g AS raw_product_weight_g,
            product_length_cm AS raw_product_length_cm,
            product_height_cm AS raw_product_height_cm,
            product_width_cm AS raw_product_width_cm,

            -- Standardize product identifiers and category
            NULLIF(TRIM(product_id), '') AS product_id,

            NULLIF(TRIM(product_category_name), '')
                AS product_category_name,

            -- Convert numeric attributes
            TRY_CONVERT(
                INT,
                NULLIF(TRIM(product_name_lenght), '')
            ) AS product_name_lenght,

            TRY_CONVERT(
                INT,
                NULLIF(TRIM(product_description_lenght), '')
            ) AS product_description_lenght,

            TRY_CONVERT(
                INT,
                NULLIF(TRIM(product_photos_qty), '')
            ) AS product_photos_qty,

            TRY_CONVERT(
                INT,
                NULLIF(TRIM(product_weight_g), '')
            ) AS product_weight_g,

            TRY_CONVERT(
                INT,
                NULLIF(TRIM(product_length_cm), '')
            ) AS product_length_cm,

            TRY_CONVERT(
                INT,
                NULLIF(TRIM(product_height_cm), '')
            ) AS product_height_cm,

            TRY_CONVERT(
                INT,
                NULLIF(TRIM(product_width_cm), '')
            ) AS product_width_cm

        INTO #Parsed
        FROM #Source;


        /*
        -----------------------------------------------------------------------
        STEP 3: VALIDATE PRODUCT RECORDS
        -----------------------------------------------------------------------
        Validate product identifiers, category length, numeric conversions,
        and business rules for product attributes.

        CONCAT_WS:
            Combines all applicable rejection reasons.
        */

        DROP TABLE IF EXISTS #Evaluated;

        SELECT
            p.*,

            NULLIF(
                CONCAT_WS(
                    '; ',

                    -- Validate product_id
                    CASE
                        WHEN p.product_id IS NULL
                            THEN 'Missing product_id'

                        WHEN LEN(p.product_id) <> 32
                            THEN 'Invalid product_id length'

                        WHEN PATINDEX(
                            '%[^0-9a-f]%',
                            p.product_id COLLATE Latin1_General_100_BIN2
                        ) > 0
                            THEN 'Invalid product_id characters'
                    END,

                    -- Validate product category
                    CASE
                        WHEN LEN(p.product_category_name) > 100
                            THEN 'Product category exceeds 100 characters'
                    END,

                    -- Validate numeric conversions
                    CASE
                        WHEN NULLIF(TRIM(p.raw_product_name_lenght), '') IS NOT NULL
                         AND p.product_name_lenght IS NULL
                            THEN 'Invalid product_name_lenght'
                    END,

                    CASE
                        WHEN NULLIF(TRIM(p.raw_product_description_lenght), '') IS NOT NULL
                         AND p.product_description_lenght IS NULL
                            THEN 'Invalid product_description_lenght'
                    END,

                    CASE
                        WHEN NULLIF(TRIM(p.raw_product_photos_qty), '') IS NOT NULL
                         AND p.product_photos_qty IS NULL
                            THEN 'Invalid product_photos_qty'
                    END,

                    CASE
                        WHEN NULLIF(TRIM(p.raw_product_weight_g), '') IS NOT NULL
                         AND p.product_weight_g IS NULL
                            THEN 'Invalid product_weight_g'
                    END,

                    CASE
                        WHEN NULLIF(TRIM(p.raw_product_length_cm), '') IS NOT NULL
                         AND p.product_length_cm IS NULL
                            THEN 'Invalid product_length_cm'
                    END,

                    CASE
                        WHEN NULLIF(TRIM(p.raw_product_height_cm), '') IS NOT NULL
                         AND p.product_height_cm IS NULL
                            THEN 'Invalid product_height_cm'
                    END,

                    CASE
                        WHEN NULLIF(TRIM(p.raw_product_width_cm), '') IS NOT NULL
                         AND p.product_width_cm IS NULL
                            THEN 'Invalid product_width_cm'
                    END,

                    -- Validate positive descriptive attributes
                    CASE
                        WHEN p.product_name_lenght <= 0
                            THEN 'Non-positive product_name_lenght'
                    END,

                    CASE
                        WHEN p.product_description_lenght <= 0
                            THEN 'Non-positive product_description_lenght'
                    END,

                    CASE
                        WHEN p.product_photos_qty <= 0
                            THEN 'Non-positive product_photos_qty'
                    END,

                    -- Validate product weight
                    CASE
                        WHEN p.product_weight_g < 0
                            THEN 'Negative product_weight_g'
                    END,

                    -- Validate product dimensions
                    CASE
                        WHEN p.product_length_cm <= 0
                            THEN 'Non-positive product_length_cm'
                    END,

                    CASE
                        WHEN p.product_height_cm <= 0
                            THEN 'Non-positive product_height_cm'
                    END,

                    CASE
                        WHEN p.product_width_cm <= 0
                            THEN 'Non-positive product_width_cm'
                    END

                ),
                ''
            ) AS rejection_reason

        INTO #Evaluated
        FROM #Parsed p;


        /*
        -----------------------------------------------------------------------
        STEP 4: IDENTIFY DUPLICATES AND RANK BY COMPLETENESS
        -----------------------------------------------------------------------
        Rank product records using the following priority:

            1. Valid records before invalid records.
            2. Higher attribute completeness.
            3. Lower staging row ID for tie-breaking.

        Invalid product IDs are assigned individual partitions so that
        unrelated invalid records are not grouped together.
        */

        DROP TABLE IF EXISTS #Ranked;

        SELECT
            e.*,

            ca.attribute_completeness,

            ROW_NUMBER() OVER
            (
                PARTITION BY
                    CASE
                        WHEN e.product_id IS NULL
                             OR LEN(e.product_id) <> 32
                             OR PATINDEX(
                                 '%[^0-9a-f]%',
                                 e.product_id COLLATE Latin1_General_100_BIN2
                             ) > 0
                            THEN CONVERT(VARCHAR(50), e.source_row_id)

                        ELSE e.product_id
                    END COLLATE Latin1_General_100_BIN2

                ORDER BY
                    CASE
                        WHEN e.rejection_reason IS NULL THEN 0
                        ELSE 1
                    END,

                    ca.attribute_completeness DESC,

                    e.source_row_id ASC

            ) AS duplicate_rank

        INTO #Ranked
        FROM #Evaluated e

        CROSS APPLY
        (
            SELECT
                (
                    CASE WHEN e.product_category_name IS NOT NULL THEN 1 ELSE 0 END +
                    CASE WHEN e.product_name_lenght IS NOT NULL THEN 1 ELSE 0 END +
                    CASE WHEN e.product_description_lenght IS NOT NULL THEN 1 ELSE 0 END +
                    CASE WHEN e.product_photos_qty IS NOT NULL THEN 1 ELSE 0 END +
                    CASE WHEN e.product_weight_g IS NOT NULL THEN 1 ELSE 0 END +
                    CASE WHEN e.product_length_cm IS NOT NULL THEN 1 ELSE 0 END +
                    CASE WHEN e.product_height_cm IS NOT NULL THEN 1 ELSE 0 END +
                    CASE WHEN e.product_width_cm IS NOT NULL THEN 1 ELSE 0 END
                ) AS attribute_completeness
        ) ca;


        /*
        -----------------------------------------------------------------------
        STEP 5: SEPARATE VALID AND REJECTED RECORDS
        -----------------------------------------------------------------------
        Valid records:
            - No validation errors.
            - Highest-ranked record for the product ID.

        Rejected records:
            - Records with validation errors.
            - Duplicate records that were not selected.
        */

        DROP TABLE IF EXISTS #Valid;
        DROP TABLE IF EXISTS #Rejected;

        SELECT *
        INTO #Valid
        FROM #Ranked
        WHERE
            rejection_reason IS NULL
            AND duplicate_rank = 1;

        SELECT *
        INTO #Rejected
        FROM #Ranked
        WHERE
            rejection_reason IS NOT NULL
            OR duplicate_rank > 1;


        /*
        -----------------------------------------------------------------------
        STEP 6: CAPTURE VALIDATION STATISTICS
        -----------------------------------------------------------------------
        Calculate the total, valid, and rejected record counts.
        */

        SELECT
            @total_records = COUNT(*)
        FROM #Ranked;

        SELECT
            @valid_records = COUNT(*)
        FROM #Valid;

        SELECT
            @rejected_records = COUNT(*)
        FROM #Rejected;


        /*
        -----------------------------------------------------------------------
        STEP 7: LOAD VALID RECORDS INTO SILVER
        -----------------------------------------------------------------------
        Perform a full refresh of silver.products.

        Only the highest-ranked valid record for each product ID
        is inserted.
        */

        TRUNCATE TABLE silver.products;

        INSERT INTO silver.products
        (
            product_id,
            product_category_name,

            product_name_lenght,
            product_description_lenght,
            product_photos_qty,

            product_weight_g,
            product_length_cm,
            product_height_cm,
            product_width_cm
        )

        SELECT
            product_id,
            product_category_name,

            product_name_lenght,
            product_description_lenght,
            product_photos_qty,

            product_weight_g,
            product_length_cm,
            product_height_cm,
            product_width_cm

        FROM #Valid;


        /*
        -----------------------------------------------------------------------
        STEP 8: INSERT REJECTED RECORDS
        -----------------------------------------------------------------------
        Perform a full refresh of silver.products_rejects.

        Preserve original Bronze values and rejection reasons.

        Duplicate records that were not selected receive an additional
        duplicate rejection reason.
        */

        TRUNCATE TABLE silver.products_rejects;

        INSERT INTO silver.products_rejects
        (
            product_id,
            product_category_name,

            product_name_lenght,
            product_description_lenght,
            product_photos_qty,

            product_weight_g,
            product_length_cm,
            product_height_cm,
            product_width_cm,

            rejection_reason
        )

        SELECT
            raw_product_id,
            raw_product_category_name,

            raw_product_name_lenght,
            raw_product_description_lenght,
            raw_product_photos_qty,

            raw_product_weight_g,
            raw_product_length_cm,
            raw_product_height_cm,
            raw_product_width_cm,

            CONCAT_WS(
                '; ',

                rejection_reason,

                CASE
                    WHEN rejection_reason IS NULL
                     AND duplicate_rank > 1
                        THEN 'Duplicate product_id: record not selected'
                END
            )

        FROM #Rejected;


        /*
        -----------------------------------------------------------------------
        STEP 9: CLEAN UP TEMPORARY TABLES
        -----------------------------------------------------------------------
        */

        DROP TABLE IF EXISTS #Rejected;
        DROP TABLE IF EXISTS #Valid;
        DROP TABLE IF EXISTS #Ranked;
        DROP TABLE IF EXISTS #Evaluated;
        DROP TABLE IF EXISTS #Parsed;
        DROP TABLE IF EXISTS #Source;


        /*
        -----------------------------------------------------------------------
        STEP 10: COMMIT TRANSACTION
        -----------------------------------------------------------------------
        */

        COMMIT TRANSACTION;


        /*
        -----------------------------------------------------------------------
        STEP 11: EXECUTION TIME CALCULATION AND SUMMARY
        -----------------------------------------------------------------------
        */

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        -- Display successful execution details

        PRINT '=============================================================';
        PRINT 'SILVER PRODUCTS LOAD COMPLETED SUCCESSFULLY';
        PRINT '=============================================================';

        PRINT 'Total Records       : ' + CAST(@total_records AS VARCHAR(20));
        PRINT 'Inserted Records    : ' + CAST(@valid_records AS VARCHAR(20));
        PRINT 'Rejected Records    : ' + CAST(@rejected_records AS VARCHAR(20));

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
        Roll back the transaction if it is still active.
        Clean up temporary tables and display error details.
        THROW preserves the original SQL error.
        */

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        DROP TABLE IF EXISTS #Rejected;
        DROP TABLE IF EXISTS #Valid;
        DROP TABLE IF EXISTS #Ranked;
        DROP TABLE IF EXISTS #Evaluated;
        DROP TABLE IF EXISTS #Parsed;
        DROP TABLE IF EXISTS #Source;

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        -- Display error details

        PRINT '=============================================================';
        PRINT 'SILVER LAYER LOAD: PRODUCTS FAILED';
        PRINT '=============================================================';

        PRINT 'Error Message       : ' + ERROR_MESSAGE();
        PRINT 'Error Number        : ' + CAST(ERROR_NUMBER() AS VARCHAR(20));
        PRINT 'Error Line          : ' + CAST(ERROR_LINE() AS VARCHAR(20));

        PRINT '-------------------------------------------------------------';

        PRINT 'Start Time          : ' + CONVERT(VARCHAR(23), @start_time, 121);
        PRINT 'End Time            : ' + CONVERT(VARCHAR(23), @end_time, 121);

        PRINT 'Duration (Seconds)  : ' + CAST(@duration_seconds AS VARCHAR(20));
        PRINT 'Duration (ms)       : ' + CAST(@duration_ms AS VARCHAR(20));

        PRINT '=============================================================';

        THROW;

    END CATCH;

END;
GO
