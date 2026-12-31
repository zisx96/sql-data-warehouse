
/*
=========================================================
Stored Procedure: silver.load_orders
=========================================================

Purpose:
    Load cleansed and validated order records from Bronze
    into Silver.

Source:
    bronze.orders
    silver.customers

Target:
    silver.orders
    silver.orders_rejected

Processing:
    1. Capture procedure execution start time.
    2. Extract and standardize raw order data from Bronze.
    3. Convert timestamp columns using TRY_CONVERT.
    4. Validate required fields, IDs, timestamps and status.
    5. Identify duplicate order IDs.
    6. Validate customer references against Silver customers.
    7. Identify date-sequence anomalies using a quality flag.
    8. Separate valid and rejected records.
    9. Perform a full refresh of silver.orders.
   10. Append rejected records to silver.orders_rejected.
   11. Commit the transaction if successful; otherwise rollback.
   12. Display execution statistics and rejection summary.

Load Strategy:
    - Full refresh for silver.orders.
    - Append-only loading for silver.orders_rejected.
    - Transaction-based loading for data consistency.

Data Quality:
    - Missing and invalid values.
    - Invalid data types and timestamps.
    - Duplicate order IDs.
    - Invalid order statuses.
    - Missing customer references.
    - Date-sequence anomaly flag.

Error Handling:
    - TRY...CATCH for exception handling.
    - XACT_ABORT ON for transaction safety.
    - Automatic rollback when an error occurs.

=========================================================
*/

CREATE OR ALTER PROCEDURE silver.load_orders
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

        PRINT 'Starting Silver Orders Load';
        PRINT 'Start Time: ' + CONVERT(VARCHAR(23), @start_time, 121);


        /*=====================================================
          STEP 1: Extract and transform Bronze data
        =====================================================*/

        DROP TABLE IF EXISTS #staged_orders;

        SELECT
            NULLIF(TRIM(order_id), '') AS order_id,
            NULLIF(TRIM(customer_id), '') AS customer_id,
            LOWER(NULLIF(TRIM(order_status), '')) AS order_status,

            NULLIF(TRIM(order_approved_at), '') AS raw_order_approved_at,
            NULLIF(TRIM(order_delivered_carrier_date), '') AS raw_order_delivered_carrier_date,
            NULLIF(TRIM(order_delivered_customer_date), '') AS raw_order_delivered_customer_date,
            NULLIF(TRIM(order_estimated_delivery_date), '') AS raw_order_estimated_delivery_date,

            TRY_CONVERT(DATETIME2(3), NULLIF(TRIM(order_purchase_timestamp), ''))
                AS order_purchase_timestamp,

            TRY_CONVERT(DATETIME2(3), NULLIF(TRIM(order_approved_at), ''))
                AS order_approved_at,

            TRY_CONVERT(DATETIME2(3), NULLIF(TRIM(order_delivered_carrier_date), ''))
                AS order_delivered_carrier_date,

            TRY_CONVERT(DATETIME2(3), NULLIF(TRIM(order_delivered_customer_date), ''))
                AS order_delivered_customer_date,

            TRY_CONVERT(DATETIME2(3), NULLIF(TRIM(order_estimated_delivery_date), ''))
                AS order_estimated_delivery_date

        INTO #staged_orders
        FROM bronze.orders;


        /*=====================================================
          STEP 2: Validate records
        =====================================================*/

        DROP TABLE IF EXISTS #validated_orders;

        ;WITH duplicate_check AS
        (
            SELECT
                s.*,
                CASE
                    WHEN s.order_id IS NOT NULL
                    THEN COUNT(*) OVER (PARTITION BY s.order_id)
                    ELSE 0
                END AS duplicate_order_count

            FROM #staged_orders s
        )

        SELECT
            d.*,

            -- Date sequence quality flag
            CASE
                WHEN d.order_approved_at < d.order_purchase_timestamp
                    THEN 0

                WHEN d.order_delivered_carrier_date < d.order_purchase_timestamp
                    THEN 0

                WHEN d.order_delivered_customer_date < d.order_delivered_carrier_date
                    THEN 0

                ELSE 1
            END AS is_date_sequence_valid,

            CONCAT_WS('; ',

                CASE
                    WHEN d.order_id IS NULL
                    THEN 'Missing order_id'
                END,

                CASE
                    WHEN d.customer_id IS NULL
                    THEN 'Missing customer_id'
                END,

                CASE
                    WHEN d.order_status IS NULL
                    THEN 'Missing order_status'
                END,

                CASE
                    WHEN d.order_purchase_timestamp IS NULL
                    THEN 'Missing or invalid purchase timestamp'
                END,

                CASE
                    WHEN d.order_id IS NOT NULL
                         AND LEN(d.order_id) <> 32
                    THEN 'Invalid order_id length'
                END,

                CASE
                    WHEN d.customer_id IS NOT NULL
                         AND LEN(d.customer_id) <> 32
                    THEN 'Invalid customer_id length'
                END,

                CASE
                    WHEN d.raw_order_approved_at IS NOT NULL
                         AND d.order_approved_at IS NULL
                    THEN 'Invalid approval timestamp'
                END,

                CASE
                    WHEN d.raw_order_delivered_carrier_date IS NOT NULL
                         AND d.order_delivered_carrier_date IS NULL
                    THEN 'Invalid carrier timestamp'
                END,

                CASE
                    WHEN d.raw_order_delivered_customer_date IS NOT NULL
                         AND d.order_delivered_customer_date IS NULL
                    THEN 'Invalid customer delivery timestamp'
                END,

                CASE
                    WHEN d.raw_order_estimated_delivery_date IS NOT NULL
                         AND d.order_estimated_delivery_date IS NULL
                    THEN 'Invalid estimated delivery timestamp'
                END,

                CASE
                    WHEN d.order_status NOT IN (
                        'approved', 'canceled', 'created', 'delivered',
                        'invoiced', 'processing', 'shipped', 'unavailable'
                    )
                    THEN 'Invalid order status'
                END,

                CASE
                    WHEN d.duplicate_order_count > 1
                    THEN 'Duplicate order_id'
                END,

                CASE
                    WHEN d.customer_id IS NOT NULL
                         AND NOT EXISTS (
                             SELECT 1
                             FROM silver.customers c
                             WHERE c.customer_id = d.customer_id
                         )
                    THEN 'Customer does not exist in Silver'
                END

            ) AS rejection_reason

        INTO #validated_orders
        FROM duplicate_check d;


        /*=====================================================
          STEP 3: Separate valid and rejected records
        =====================================================*/

        DROP TABLE IF EXISTS #valid_orders;
        DROP TABLE IF EXISTS #rejected_orders;

        SELECT *
        INTO #valid_orders
        FROM #validated_orders
        WHERE NULLIF(rejection_reason, '') IS NULL;

        SELECT *
        INTO #rejected_orders
        FROM #validated_orders
        WHERE NULLIF(rejection_reason, '') IS NOT NULL;


        /*=====================================================
          STEP 4: Capture validation statistics
        =====================================================*/

        SELECT
            @total_records = COUNT(*)
        FROM #validated_orders;

        SELECT
            @valid_records = COUNT(*)
        FROM #valid_orders;

        SELECT
            @rejected_records = COUNT(*)
        FROM #rejected_orders;


        /*=====================================================
          STEP 5: Load valid records into Silver
        =====================================================*/

        BEGIN TRANSACTION;

        -- Full refresh of Silver orders
        TRUNCATE TABLE silver.orders;

        INSERT INTO silver.orders
        (
            order_id,
            customer_id,
            order_status,
            order_purchase_timestamp,
            order_approved_at,
            order_delivered_carrier_date,
            order_delivered_customer_date,
            order_estimated_delivery_date,
            is_date_sequence_valid
        )
        SELECT
            order_id,
            customer_id,
            order_status,
            order_purchase_timestamp,
            order_approved_at,
            order_delivered_carrier_date,
            order_delivered_customer_date,
            order_estimated_delivery_date,
            is_date_sequence_valid
        FROM #valid_orders;


        /*=====================================================
          STEP 6: Store rejected records
        =====================================================*/

        -- Append rejected records; preserve previous history

        INSERT INTO silver.orders_rejected
        (
            order_id,
            customer_id,
            order_status,
            order_purchase_timestamp,
            order_approved_at,
            order_delivered_carrier_date,
            order_delivered_customer_date,
            order_estimated_delivery_date,
            rejection_reason
        )
        SELECT
            order_id,
            customer_id,
            order_status,
            CONVERT(VARCHAR(100), order_purchase_timestamp, 121),
            raw_order_approved_at,
            raw_order_delivered_carrier_date,
            raw_order_delivered_customer_date,
            raw_order_estimated_delivery_date,
            rejection_reason
        FROM #rejected_orders;


        /*=====================================================
          STEP 7: Commit transaction
        =====================================================*/

        COMMIT TRANSACTION;


        /*=====================================================
          STEP 8: Execution summary
        =====================================================*/

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);

        PRINT 'Silver Orders Load Completed Successfully';

        PRINT 'Total Records: ' + CAST(@total_records AS VARCHAR(20));
        PRINT 'Valid Records: ' + CAST(@valid_records AS VARCHAR(20));
        PRINT 'Rejected Records: ' + CAST(@rejected_records AS VARCHAR(20));
        PRINT 'Duration: ' + CAST(@duration_seconds AS VARCHAR(20)) + ' seconds';
        PRINT 'Duration (ms): ' + CAST(@duration_ms AS VARCHAR(20));

    END TRY

    BEGIN CATCH

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        PRINT 'Silver Orders Load Failed';
        PRINT ERROR_MESSAGE();

        THROW;

    END CATCH

END;
GO
