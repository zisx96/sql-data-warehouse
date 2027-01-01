/*
===============================================================================
Stored Procedure: silver.load_order_items
===============================================================================

Purpose:
    Load cleansed, standardized, and validated order item records
    from Bronze into Silver.

Source:
    bronze.order_items

Targets:
    silver.order_items
    silver.order_items_rejected

Processing:
    1. Capture procedure execution start time.
    2. Begin transaction and perform a full refresh.
    3. Extract raw Bronze records while preserving original values.
    4. Standardize and convert source columns into appropriate data types.
    5. Validate mandatory fields, data types, numeric values,
       identifier lengths, and composite key uniqueness.
    6. Generate rejection reasons for invalid records.
    7. Insert rejected records with original source values.
    8. Insert valid records into Silver.
    9. Capture total, valid, and rejected record counts.
    10. Display execution summary and duration.
    11. Commit the transaction if successful; otherwise roll back.

Validation Rules:
    - order_id, product_id, and seller_id must be non-empty
      32-character identifiers.
    - order_item_id must be a valid positive integer.
    - shipping_limit_date must be a valid datetime.
    - price and freight_value must be valid non-negative decimals.
    - (order_id, order_item_id) must be unique.

Deduplication Strategy:
    - Duplicate composite keys are rejected.
    - All records sharing a duplicate composite key are rejected.

Error Handling:
    - XACT_ABORT ensures transaction safety.
    - TRY...CATCH handles errors.
    - THROW returns the original error to the caller.

Load Strategy:
    Full Refresh
===============================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_order_items
AS
BEGIN

    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- Variables for execution time tracking
    DECLARE @start_time DATETIME2(3);
    DECLARE @end_time DATETIME2(3);
    DECLARE @duration_seconds INT;
    DECLARE @duration_ms BIGINT;

    -- Variables for load summary
    DECLARE @total_records BIGINT = 0;
    DECLARE @valid_records BIGINT = 0;
    DECLARE @rejected_records BIGINT = 0;

    -- Capture procedure execution start time
    SET @start_time = SYSDATETIME();

    BEGIN TRY

        -- Start transaction to ensure atomic loading
        BEGIN TRANSACTION;


        /*
        -----------------------------------------------------------------------
        STEP 1: FULL REFRESH
        -----------------------------------------------------------------------
        Remove existing Silver and rejected records before loading
        the latest complete Bronze dataset.
        */

        TRUNCATE TABLE silver.order_items;
        TRUNCATE TABLE silver.order_items_rejected;


        /*
        -----------------------------------------------------------------------
        STEP 2: EXTRACT AND STANDARDIZE BRONZE DATA
        -----------------------------------------------------------------------
        Preserve original source values for rejection traceability.

        Transformations:
            - TRIM(): Remove leading and trailing spaces.
            - NULLIF(): Convert empty strings into NULL.
            - TRY_CONVERT(): Safely convert source values into
              appropriate SQL Server data types.
        */

        DROP TABLE IF EXISTS #staged_order_items;

        SELECT
            -- Preserve original source values
            b.order_id AS raw_order_id,
            b.order_item_id AS raw_order_item_id,
            b.product_id AS raw_product_id,
            b.seller_id AS raw_seller_id,
            b.shipping_limit_date AS raw_shipping_limit_date,
            b.price AS raw_price,
            b.freight_value AS raw_freight_value,

            -- Standardize and convert values
            NULLIF(TRIM(b.order_id), '') AS order_id,

            TRY_CONVERT(
                INT,
                NULLIF(TRIM(b.order_item_id), '')
            ) AS order_item_id,

            NULLIF(TRIM(b.product_id), '') AS product_id,
            NULLIF(TRIM(b.seller_id), '') AS seller_id,

            TRY_CONVERT(
                DATETIME2(3),
                NULLIF(TRIM(b.shipping_limit_date), '')
            ) AS shipping_limit_date,

            TRY_CONVERT(
                DECIMAL(10,2),
                NULLIF(TRIM(b.price), '')
            ) AS price,

            TRY_CONVERT(
                DECIMAL(10,2),
                NULLIF(TRIM(b.freight_value), '')
            ) AS freight_value

        INTO #staged_order_items
        FROM bronze.order_items b;


        /*
        -----------------------------------------------------------------------
        STEP 3: VALIDATE RECORDS AND GENERATE REJECTION REASONS
        -----------------------------------------------------------------------
        Validate mandatory fields, data types, numeric values,
        identifier lengths, and composite key uniqueness.

        CONCAT_WS:
            Combines all applicable rejection reasons.

        duplicate_key_count:
            Identifies all records sharing the same
            (order_id, order_item_id) composite key.

        All records sharing a duplicate composite key are rejected.
        */

        DROP TABLE IF EXISTS #validated_order_items;

        SELECT
            d.*,

            CONCAT_WS(
                '; ',

                CASE
                    WHEN d.order_id IS NULL
                        THEN 'Missing order_id'
                END,

                CASE
                    WHEN d.order_item_id IS NULL
                        THEN 'Missing or invalid order_item_id'
                END,

                CASE
                    WHEN d.order_item_id <= 0
                        THEN 'Invalid order_item_id'
                END,

                CASE
                    WHEN d.product_id IS NULL
                        THEN 'Missing product_id'
                END,

                CASE
                    WHEN d.seller_id IS NULL
                        THEN 'Missing seller_id'
                END,

                CASE
                    WHEN d.shipping_limit_date IS NULL
                        THEN 'Missing or invalid shipping_limit_date'
                END,

                CASE
                    WHEN d.price IS NULL
                        THEN 'Missing or invalid price'
                END,

                CASE
                    WHEN d.price < 0
                        THEN 'Negative price'
                END,

                CASE
                    WHEN d.freight_value IS NULL
                        THEN 'Missing or invalid freight_value'
                END,

                CASE
                    WHEN d.freight_value < 0
                        THEN 'Negative freight_value'
                END,

                CASE
                    WHEN d.order_id IS NOT NULL
                     AND LEN(d.order_id) <> 32
                        THEN 'Invalid order_id length'
                END,

                CASE
                    WHEN d.product_id IS NOT NULL
                     AND LEN(d.product_id) <> 32
                        THEN 'Invalid product_id length'
                END,

                CASE
                    WHEN d.seller_id IS NOT NULL
                     AND LEN(d.seller_id) <> 32
                        THEN 'Invalid seller_id length'
                END,

                CASE
                    WHEN d.order_id IS NOT NULL
                     AND d.order_item_id IS NOT NULL
                     AND d.duplicate_key_count > 1
                        THEN 'Duplicate order_id and order_item_id'
                END

            ) AS rejection_reason

        INTO #validated_order_items

        FROM
        (
            SELECT
                s.*,

                COUNT(*) OVER (
                    PARTITION BY
                        s.order_id,
                        s.order_item_id
                ) AS duplicate_key_count

            FROM #staged_order_items s

        ) d;


        /*
        -----------------------------------------------------------------------
        STEP 4: INSERT REJECTED RECORDS
        -----------------------------------------------------------------------
        Insert invalid records and duplicate composite keys into
        the rejected table, preserving original source values.
        */

        INSERT INTO silver.order_items_rejected
        (
            order_id,
            order_item_id,
            product_id,
            seller_id,
            shipping_limit_date,
            price,
            freight_value,
            rejection_reason
        )

        SELECT
            raw_order_id,
            raw_order_item_id,
            raw_product_id,
            raw_seller_id,
            raw_shipping_limit_date,
            raw_price,
            raw_freight_value,
            rejection_reason

        FROM #validated_order_items
        WHERE NULLIF(rejection_reason, '') IS NOT NULL;


        /*
        -----------------------------------------------------------------------
        STEP 5: EXTRACT VALID RECORDS
        -----------------------------------------------------------------------
        Create a temporary table containing only records that
        pass all validation rules.
        */

        DROP TABLE IF EXISTS #valid_order_items;

        SELECT
            *
        INTO #valid_order_items
        FROM #validated_order_items
        WHERE NULLIF(rejection_reason, '') IS NULL;


        /*
        -----------------------------------------------------------------------
        STEP 6: LOAD VALID RECORDS INTO SILVER
        -----------------------------------------------------------------------
        Insert validated records into the Silver order_items table.
        */

        INSERT INTO silver.order_items
        (
            order_id,
            order_item_id,
            product_id,
            seller_id,
            shipping_limit_date,
            price,
            freight_value
        )

        SELECT
            order_id,
            order_item_id,
            product_id,
            seller_id,
            shipping_limit_date,
            price,
            freight_value

        FROM #valid_order_items;


        /*
        -----------------------------------------------------------------------
        STEP 7: CAPTURE LOAD SUMMARY
        -----------------------------------------------------------------------
        Calculate the total, valid, and rejected record counts.
        */

        SELECT
            @total_records = COUNT_BIG(*)
        FROM #staged_order_items;

        SELECT
            @valid_records = COUNT_BIG(*)
        FROM silver.order_items;

        SELECT
            @rejected_records = COUNT_BIG(*)
        FROM silver.order_items_rejected;


        /*
        -----------------------------------------------------------------------
        STEP 8: CLEAN UP TEMPORARY TABLES
        -----------------------------------------------------------------------
        Remove temporary staging tables after processing.
        */

        DROP TABLE IF EXISTS #valid_order_items;
        DROP TABLE IF EXISTS #validated_order_items;
        DROP TABLE IF EXISTS #staged_order_items;


        /*
        -----------------------------------------------------------------------
        STEP 9: COMMIT TRANSACTION AND CALCULATE EXECUTION TIME
        -----------------------------------------------------------------------
        */

        COMMIT TRANSACTION;

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        /*
        -----------------------------------------------------------------------
        STEP 10: DISPLAY EXECUTION SUMMARY
        -----------------------------------------------------------------------
        */

        PRINT '=============================================================';
        PRINT 'SILVER ORDER ITEMS LOAD COMPLETED SUCCESSFULLY';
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
        THROW preserves and returns the original SQL error.
        */

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        DROP TABLE IF EXISTS #valid_order_items;
        DROP TABLE IF EXISTS #validated_order_items;
        DROP TABLE IF EXISTS #staged_order_items;

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        -- Display error details

        PRINT '=============================================================';
        PRINT 'SILVER LAYER LOAD: ORDER ITEMS FAILED';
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
