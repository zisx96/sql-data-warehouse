/*
=========================================================
Stored Procedure: silver.load_products
=========================================================

Purpose:
    Load cleansed and validated product records from Bronze
    into Silver.

Source:
    bronze.products

Target:
    silver.products
    silver.products_rejects

Processing:
    1. Capture procedure execution start time.
    2. Extract raw product data from Bronze.
    3. Normalize empty strings into NULL values.
    4. Convert numeric attributes using TRY_CONVERT.
    5. Validate product IDs, categories and numeric attributes.
    6. Identify duplicate product IDs.
    7. Select the valid duplicate record with the highest
       attribute completeness.
    8. Separate valid and rejected records.
    9. Capture validation statistics.
   10. Perform a full refresh of silver.products.
   11. Store invalid and duplicate records in
       silver.products_rejects.
   12. Commit the transaction if successful; otherwise rollback.
   13. Display execution statistics.

Load Strategy:
    - Full refresh for silver.products.
    - Full refresh for silver.products_rejects.
    - Transaction-based loading for data consistency.

Data Quality:
    - Missing and invalid product IDs.
    - Invalid product ID length and characters.
    - Invalid numeric conversions.
    - Non-positive descriptive numeric attributes.
    - Negative product weight.
    - Non-positive product dimensions.
    - Duplicate product IDs.
    - Attribute completeness-based duplicate selection.

Business Rules:
    - Missing optional product attributes are retained as NULL.
    - Zero product weight is allowed and preserved.
    - Duplicate records are ranked by validity and attribute
      completeness. Ties are resolved using staging order.
    - Bronze records are never modified.

Error Handling:
    - TRY...CATCH for exception handling.
    - XACT_ABORT ON for transaction safety.
    - Automatic rollback when an error occurs.

=========================================================
*/

CREATE OR ALTER PROCEDURE silver.load_products
AS
BEGIN

    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- Execution tracking variables
    DECLARE @start_time DATETIME2(3);
    DECLARE @end_time DATETIME2(3);
    DECLARE @duration_seconds INT;
    DECLARE @duration_ms BIGINT;

    DECLARE @total_records INT;
    DECLARE @valid_records INT;
    DECLARE @rejected_records INT;

    SET @start_time = SYSDATETIME();

    BEGIN TRY

        PRINT 'Starting Silver Products Load';
        PRINT 'Start Time: ' + CONVERT(VARCHAR(23), @start_time, 121);


        /*=====================================================
          STEP 1: Extract raw records from Bronze
        =====================================================*/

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


        /*=====================================================
          STEP 2: Normalize and convert product attributes
        =====================================================*/

        SELECT
            source_row_id,

            product_id AS raw_product_id,
            product_category_name AS raw_product_category_name,

            product_name_lenght AS raw_product_name_lenght,
            product_description_lenght AS raw_product_description_lenght,
            product_photos_qty AS raw_product_photos_qty,

            product_weight_g AS raw_product_weight_g,
            product_length_cm AS raw_product_length_cm,
            product_height_cm AS raw_product_height_cm,
            product_width_cm AS raw_product_width_cm,

            NULLIF(TRIM(product_id), '') AS product_id,

            NULLIF(TRIM(product_category_name), '')
                AS product_category_name,

            TRY_CONVERT(INT, NULLIF(TRIM(product_name_lenght), ''))
                AS product_name_lenght,

            TRY_CONVERT(INT, NULLIF(TRIM(product_description_lenght), ''))
                AS product_description_lenght,

            TRY_CONVERT(INT, NULLIF(TRIM(product_photos_qty), ''))
                AS product_photos_qty,

            TRY_CONVERT(INT, NULLIF(TRIM(product_weight_g), ''))
                AS product_weight_g,

            TRY_CONVERT(INT, NULLIF(TRIM(product_length_cm), ''))
                AS product_length_cm,

            TRY_CONVERT(INT, NULLIF(TRIM(product_height_cm), ''))
                AS product_height_cm,

            TRY_CONVERT(INT, NULLIF(TRIM(product_width_cm), ''))
                AS product_width_cm

        INTO #Parsed

        FROM #Source;


        /*=====================================================
          STEP 3: Validate product records
        =====================================================*/

        SELECT
            p.*,

            NULLIF(
                CONCAT_WS('; ',

                    CASE
                        WHEN p.product_id IS NULL
                        THEN 'Missing product_id'
                    END,

                    CASE
                        WHEN p.product_id IS NOT NULL
                             AND LEN(p.product_id) <> 32
                        THEN 'Invalid product_id length'
                    END,

                    CASE
                        WHEN p.product_id IS NOT NULL
                             AND PATINDEX(
                                 '%[^0-9a-f]%',
                                 p.product_id COLLATE Latin1_General_100_BIN2
                             ) > 0
                        THEN 'Invalid product_id characters'
                    END,

                    CASE
                        WHEN LEN(p.product_category_name) > 100
                        THEN 'Product category exceeds 100 characters'
                    END,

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

                    CASE
                        WHEN p.product_weight_g < 0
                        THEN 'Negative product_weight_g'
                    END,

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


        /*=====================================================
          STEP 4: Identify duplicate product IDs
                  and rank records by completeness
        =====================================================*/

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


        /*=====================================================
          STEP 5: Capture validation statistics
        =====================================================*/

        SELECT
            @total_records = COUNT(*)
        FROM #Ranked;

        SELECT
            @valid_records = COUNT(*)
        FROM #Ranked
        WHERE
            rejection_reason IS NULL
            AND duplicate_rank = 1;

        SELECT
            @rejected_records = COUNT(*)
        FROM #Ranked
        WHERE
            rejection_reason IS NOT NULL
            OR duplicate_rank > 1;


        /*=====================================================
          STEP 6: Load valid records into Silver
        =====================================================*/

        BEGIN TRANSACTION;

        -- Full refresh of Silver products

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

        FROM #Ranked

        WHERE
            rejection_reason IS NULL
            AND duplicate_rank = 1;


        /*=====================================================
          STEP 7: Store rejected records
        =====================================================*/

        -- Full refresh of rejected product records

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

        FROM #Ranked

        WHERE
            rejection_reason IS NOT NULL
            OR duplicate_rank > 1;


        /*=====================================================
          STEP 8: Commit transaction
        =====================================================*/

        COMMIT TRANSACTION;


        /*=====================================================
          STEP 9: Execution summary
        =====================================================*/

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);

        PRINT 'Silver Products Load Completed Successfully';

        PRINT 'Total Records: ' + CAST(@total_records AS VARCHAR(20));
        PRINT 'Valid Records: ' + CAST(@valid_records AS VARCHAR(20));
        PRINT 'Rejected Records: ' + CAST(@rejected_records AS VARCHAR(20));

        PRINT 'Duration: '
            + CAST(@duration_seconds AS VARCHAR(20)) + ' seconds';

        PRINT 'Duration (ms): '
            + CAST(@duration_ms AS VARCHAR(20));


    END TRY

    BEGIN CATCH

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        PRINT 'Silver Products Load Failed';
        PRINT ERROR_MESSAGE();

        THROW;

    END CATCH

END;
GO
