
/*
===============================================================================
Stored Procedure: silver.load_orders
===============================================================================

Purpose:
    Load cleansed and validated order records from Bronze into Silver.

Source:
    bronze.orders
    silver.customers

Targets:
    silver.orders
    silver.orders_rejected

Processing:
    1. Capture procedure execution start time.
    2. Extract and standardize raw order data from Bronze.
    3. Convert timestamp columns into appropriate data types.
    4. Identify duplicate order IDs.
    5. Validate required fields, identifiers, timestamps, and order status.
    6. Validate customer references against Silver customers.
    7. Identify date-sequence anomalies using a quality flag.
    8. Separate valid and rejected records.
    9. Perform a full refresh of silver.orders.
    10. Append rejected records to silver.orders_rejected.
    11. Commit transaction and capture execution statistics.

Validation Rules:
    - order_id and customer_id must be present and 32 characters long.
    - order_status must be a recognized status.
    - Purchase timestamp must be valid.
    - Optional timestamps must be valid when provided.
    - order_id must be unique.
    - customer_id must exist in silver.customers.
    - Date-sequence anomalies are retained with a quality flag.

Business Rules:
    - Date-sequence anomalies do not automatically reject records.
    - Silver orders use a full-refresh strategy.
    - Rejected records are appended to preserve rejection history.

Error Handling:
    - XACT_ABORT ensures transaction safety.
    - TRY...CATCH handles errors.
    - THROW returns the original error to the caller.

Load Strategy:
    Full Refresh: silver.orders
    Append Only: silver.orders_rejected
===============================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_orders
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
    DECLARE @total_records BIGINT = 0;
    DECLARE @valid_records BIGINT = 0;
    DECLARE @rejected_records BIGINT = 0;

    -- Capture procedure execution start time
    SET @start_time = SYSDATETIME();

    BEGIN TRY

        PRINT '=============================================================';
        PRINT 'Loading Silver Orders';
        PRINT '=============================================================';

        -- Start transaction to ensure atomic loading
        BEGIN TRANSACTION;


        /*
        -----------------------------------------------------------------------
        STEP 1: EXTRACT AND STANDARDIZE BRONZE DATA
        -----------------------------------------------------------------------
        Extract raw order records while standardizing identifiers,
        order status, and timestamp values.
        */

        DROP TABLE IF EXISTS #staged_orders;

        SELECT
            NULLIF(TRIM(order_id), '') AS order_id,
            NULLIF(TRIM(customer_id), '') AS customer_id,
            LOWER(NULLIF(TRIM(order_status), '')) AS order_status,

            NULLIF(TRIM(order_approved_at), '') AS raw_order_approved_at,
            NULLIF(TRIM(order_delivered_carrier_date), '') AS raw_order_delivered_carrier_date,
            NULLIF(TRIM(order_delivered_customer_date), '') AS raw_order_delivered_customer_date,
            NULLIF(TRIM(order_estimated_delivery_date), '') AS raw_order_estimated_delivery_date,

            TRY_CONVERT(
                DATETIME2(3),
                NULLIF(TRIM(order_purchase_timestamp), '')
            ) AS order_purchase_timestamp,

            TRY_CONVERT(
                DATETIME2(3),
                NULLIF(TRIM(order_approved_at), '')
            ) AS order_approved_at,

            TRY_CONVERT(
                DATETIME2(3),
                NULLIF(TRIM(order_delivered_carrier_date), '')
            ) AS order_delivered_carrier_date,

            TRY_CONVERT(
                DATETIME2(3),
                NULLIF(TRIM(order_delivered_customer_date), '')
            ) AS order_delivered_customer_date,

            TRY_CONVERT(
                DATETIME2(3),
                NULLIF(TRIM(order_estimated_delivery_date), '')
            ) AS order_estimated_delivery_date

        INTO #staged_orders
        FROM bronze.orders;


        /*
        -----------------------------------------------------------------------
        STEP 2: IDENTIFY DUPLICATES AND VALIDATE RECORDS
        -----------------------------------------------------------------------
        Identify duplicate order IDs and validate all required fields,
        timestamps, order status, and customer references.
        */

        DROP TABLE IF EXISTS #validated_orders;

        ;WITH duplicate_check AS
        (
            SELECT
                s.*,

                CASE
                    WHEN s.order_id IS NOT NULL
                        THEN COUNT(*) OVER (
                            PARTITION BY s.order_id
                        )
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

            -- Generate rejection reasons
            CONCAT_WS(
                '; ',

                CASE
                    WHEN d.order_id IS NULL
                        THEN 'Missing order_id'

                    WHEN LEN(d.order_id) <> 32
                        THEN 'Invalid order_id length'
                END,

                CASE
                    WHEN d.customer_id IS NULL
                        THEN 'Missing customer_id'

                    WHEN LEN(d.customer_id) <> 32
                        THEN 'Invalid customer_id length'
                END,

                CASE
                    WHEN d.order_status IS NULL
                        THEN 'Missing order_status'

                    WHEN d.order_status NOT IN (
                        'approved',
                        'canceled',
                        'created',
                        'delivered',
                        'invoiced',
                        'processing',
                        'shipped',
                        'unavailable'
                    )
                        THEN 'Invalid order status'
                END,

                CASE
                    WHEN d.order_purchase_timestamp IS NULL
                        THEN 'Missing or invalid purchase timestamp'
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


        /*
        -----------------------------------------------------------------------
        STEP 3: SEPARATE VALID AND REJECTED RECORDS
        -----------------------------------------------------------------------
        Separate records based on the generated rejection reasons.
        */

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


        /*
        -----------------------------------------------------------------------
        STEP 4: CAPTURE VALIDATION STATISTICS
        -----------------------------------------------------------------------
        Calculate the total, valid, and rejected record counts.
        */

        SELECT
            @total_records = COUNT_BIG(*)
        FROM #validated_orders;

        SELECT
            @valid_records = COUNT_BIG(*)
        FROM #valid_orders;

        SELECT
            @rejected_records = COUNT_BIG(*)
        FROM #rejected_orders;


        /*
        -----------------------------------------------------------------------
        STEP 5: LOAD VALID RECORDS INTO SILVER
        -----------------------------------------------------------------------
        Perform a full refresh of silver.orders.
        */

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


        /*
        -----------------------------------------------------------------------
        STEP 6: INSERT REJECTED RECORDS
        -----------------------------------------------------------------------
        Append rejected records to silver.orders_rejected.
        */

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

            CONVERT(
                VARCHAR(100),
                order_purchase_timestamp,
                121
            ),

            raw_order_approved_at,
            raw_order_delivered_carrier_date,
            raw_order_delivered_customer_date,
            raw_order_estimated_delivery_date,
            rejection_reason

        FROM #rejected_orders;


        /*
        -----------------------------------------------------------------------
        STEP 7: CLEAN UP TEMPORARY TABLES
        -----------------------------------------------------------------------
        Remove temporary staging and validation tables.
        */

        DROP TABLE IF EXISTS #rejected_orders;
        DROP TABLE IF EXISTS #valid_orders;
        DROP TABLE IF EXISTS #validated_orders;
        DROP TABLE IF EXISTS #staged_orders;


        /*
        -----------------------------------------------------------------------
        STEP 8: COMMIT TRANSACTION
        -----------------------------------------------------------------------
        Commit all changes after successful processing.
        */

        COMMIT TRANSACTION;


        /*
        -----------------------------------------------------------------------
        STEP 9: EXECUTION SUMMARY
        -----------------------------------------------------------------------
        */

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        PRINT '=============================================================';
        PRINT 'SILVER ORDERS LOAD COMPLETED SUCCESSFULLY';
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
        */

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        DROP TABLE IF EXISTS #rejected_orders;
        DROP TABLE IF EXISTS #valid_orders;
        DROP TABLE IF EXISTS #validated_orders;
        DROP TABLE IF EXISTS #staged_orders;

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        PRINT '=============================================================';
        PRINT 'SILVER ORDERS LOAD FAILED';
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
