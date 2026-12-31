/*
=========================================================
Stored Procedure: silver.load_order_items
=========================================================

Purpose:
    Load cleansed, standardized, and validated order item
    records from the Bronze layer into the Silver layer.

Source:
    bronze.order_items

Target:
    silver.order_items

Rejected Records:
    silver.order_items_rejected

Processing:
    1. Capture procedure execution start time.
    2. Begin transaction and perform a full refresh of
       Silver and rejected tables.
    3. Extract raw Bronze records while preserving original
       values for traceability.
    4. Standardize and convert source columns into
       appropriate SQL Server data types.
    5. Validate mandatory fields, data types, numeric
       values, identifier lengths, and composite key
       uniqueness.
    6. Generate rejection reasons for invalid records.
    7. Insert rejected records with original source values
       into the rejected table.
    8. Insert valid records into silver.order_items.
    9. Capture valid and rejected record counts and
       execution duration.
    10. Commit the transaction if successful; otherwise,
        roll back and raise the error.

Validation Rules:
    - order_id, product_id, and seller_id must be
      non-empty 32-character identifiers.
    - order_item_id must be a valid positive integer.
    - shipping_limit_date must be a valid datetime.
    - price and freight_value must be valid non-negative
      decimal values.
    - (order_id, order_item_id) must be unique.

Deduplication Strategy:
    - Duplicate composite keys are rejected.
    - All records sharing a duplicate composite key are
      rejected rather than arbitrarily selecting one.

Transaction Handling:
    - Uses TRY...CATCH for error handling.
    - Uses XACT_ABORT ON for transaction safety.
    - Rolls back the transaction if an error occurs.

Execution Tracking:
    - Records procedure start and end times.
    - Reports valid records, rejected records, and
      execution duration.

=========================================================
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
    DECLARE @valid_records BIGINT;
    DECLARE @rejected_records BIGINT;

    SET @start_time = SYSDATETIME();

    BEGIN TRY

        BEGIN TRANSACTION;

        PRINT 'Starting Silver Order Items Load';

        ---------------------------------------------------
        -- 1. Full refresh
        ---------------------------------------------------

        TRUNCATE TABLE silver.order_items;
        TRUNCATE TABLE silver.order_items_rejected;

        ---------------------------------------------------
        -- 2. Extract and standardize Bronze data
        ---------------------------------------------------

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

            TRY_CONVERT(INT,
                NULLIF(TRIM(b.order_item_id), '')
            ) AS order_item_id,

            NULLIF(TRIM(b.product_id), '') AS product_id,
            NULLIF(TRIM(b.seller_id), '') AS seller_id,

            TRY_CONVERT(DATETIME2(3),
                NULLIF(TRIM(b.shipping_limit_date), '')
            ) AS shipping_limit_date,

            TRY_CONVERT(DECIMAL(10,2),
                NULLIF(TRIM(b.price), '')
            ) AS price,

            TRY_CONVERT(DECIMAL(10,2),
                NULLIF(TRIM(b.freight_value), '')
            ) AS freight_value

        INTO #staged_order_items
        FROM bronze.order_items b;

        ---------------------------------------------------
        -- 3. Validate records and generate rejection reasons
        ---------------------------------------------------

        DROP TABLE IF EXISTS #validated_order_items;

        SELECT
            d.*,

            CONCAT_WS('; ',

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

        ---------------------------------------------------
        -- 4. Insert rejected records
        ---------------------------------------------------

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

        ---------------------------------------------------
        -- 5. Extract valid records
        ---------------------------------------------------

        DROP TABLE IF EXISTS #valid_order_items;

        SELECT *
        INTO #valid_order_items
        FROM #validated_order_items
        WHERE NULLIF(rejection_reason, '') IS NULL;

        ---------------------------------------------------
        -- 6. Load valid records into Silver
        ---------------------------------------------------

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

        ---------------------------------------------------
        -- 7. Capture load summary
        ---------------------------------------------------

        SELECT @valid_records = COUNT(*)
        FROM silver.order_items;

        SELECT @rejected_records = COUNT(*)
        FROM silver.order_items_rejected;

        ---------------------------------------------------
        -- 8. Execution time tracking
        ---------------------------------------------------

        SET @end_time = SYSDATETIME();

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        COMMIT TRANSACTION;

        ---------------------------------------------------
        -- 9. Display execution summary
        ---------------------------------------------------

        PRINT 'Silver Order Items Load Completed';

        PRINT 'Valid Records: '
            + CAST(@valid_records AS VARCHAR(20));

        PRINT 'Rejected Records: '
            + CAST(@rejected_records AS VARCHAR(20));

        PRINT 'Execution Duration (Seconds): '
            + CAST(@duration_seconds AS VARCHAR(20));

        PRINT 'Execution Duration (Milliseconds): '
            + CAST(@duration_ms AS VARCHAR(20));

    END TRY

    BEGIN CATCH

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        PRINT 'Error Occurred During Silver Order Items Load';

        PRINT 'Error Message: ' + ERROR_MESSAGE();

        PRINT 'Error Number: '
            + CAST(ERROR_NUMBER() AS VARCHAR(20));

        PRINT 'Error Line: '
            + CAST(ERROR_LINE() AS VARCHAR(20));

        THROW;

    END CATCH;

END;
GO
