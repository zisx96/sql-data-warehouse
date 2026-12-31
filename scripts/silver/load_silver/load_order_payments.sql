
/*
=========================================================
Stored Procedure: silver.load_order_payments
=========================================================
Purpose:
    Load cleansed and validated payment records
    from Bronze into Silver.

Processing:
    1. Capture procedure execution start time.
    2. Begin transaction.
    3. Perform full refresh of Silver and rejected tables.
    4. Standardize Bronze payment records.
    5. Validate required fields and data types.
    6. Validate payment identifiers and order references.
    7. Validate payment types.
    8. Identify duplicate payment records.
    9. Identify payment sequence anomalies.
   10. Correct zero installments for credit-card payments
       from 0 to 1 as a documented Silver transformation.
   11. Insert rejected records with rejection reasons.
   12. Insert valid records into Silver.
   13. Commit transaction and report execution statistics.

Notes:
    - Payment sequence anomalies are retained in Silver.
    - payment_type = 'not_defined' is retained.
    - payment_value = 0 is retained.
    - Original Bronze data is not modified.
=========================================================
*/

CREATE OR ALTER PROCEDURE silver.load_order_payments
AS
BEGIN

    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    -- Variables for execution time tracking
    DECLARE @start_time DATETIME2(3);
    DECLARE @end_time DATETIME2(3);
    DECLARE @duration_seconds INT;
    DECLARE @duration_ms BIGINT;

    DECLARE @inserted_rows INT = 0;
    DECLARE @rejected_rows INT = 0;
    DECLARE @corrected_rows INT = 0;

    -- Capture procedure execution start time
    SET @start_time = SYSDATETIME();

    BEGIN TRY

        PRINT '=============================================';
        PRINT 'Loading Silver Order Payments';
        PRINT '=============================================';

        BEGIN TRANSACTION;

        --------------------------------------------------
        -- 1. Full refresh of Silver and rejected tables
        --------------------------------------------------

        TRUNCATE TABLE silver.order_payments;
        TRUNCATE TABLE silver.order_payments_rejects;


        --------------------------------------------------
        -- 2. Stage and standardize Bronze records
        --------------------------------------------------

        IF OBJECT_ID('tempdb..#stg_order_payments') IS NOT NULL
            DROP TABLE #stg_order_payments;

        SELECT

            -- Original Bronze values
            CONVERT(VARCHAR(50), bp.order_id) AS raw_order_id,
            CONVERT(VARCHAR(50), bp.payment_sequential) AS raw_payment_sequential,
            CONVERT(VARCHAR(50), bp.payment_type) AS raw_payment_type,
            CONVERT(VARCHAR(50), bp.payment_installments) AS raw_payment_installments,
            CONVERT(VARCHAR(50), bp.payment_value) AS raw_payment_value,

            -- Standardized values
            NULLIF(TRIM(bp.order_id), '') AS order_id,
            NULLIF(TRIM(bp.payment_sequential), '') AS payment_sequential,
            NULLIF(LOWER(TRIM(bp.payment_type)), '') AS payment_type,
            NULLIF(TRIM(bp.payment_installments), '') AS payment_installments,
            NULLIF(TRIM(bp.payment_value), '') AS payment_value,

            -- Converted values
            TRY_CONVERT(INT, NULLIF(TRIM(bp.payment_sequential), ''))
                AS payment_sequential_int,

            TRY_CONVERT(INT, NULLIF(TRIM(bp.payment_installments), ''))
                AS payment_installments_int,

            TRY_CONVERT(DECIMAL(10,2), NULLIF(TRIM(bp.payment_value), ''))
                AS payment_value_decimal

        INTO #stg_order_payments
        FROM bronze.order_payments bp;


        --------------------------------------------------
        -- 3. Calculate payment sequence statistics
        --------------------------------------------------
        -- Sequence numbers are evaluated per order.
        -- A valid sequence should start at 1 and be
        -- continuous (1,2,3...).
        --------------------------------------------------

        IF OBJECT_ID('tempdb..#payment_sequence_stats') IS NOT NULL
            DROP TABLE #payment_sequence_stats;

        SELECT
            order_id,
            MIN(payment_sequential_int) AS min_sequence,
            MAX(payment_sequential_int) AS max_sequence,
            COUNT(DISTINCT payment_sequential_int) AS sequence_count

        INTO #payment_sequence_stats

        FROM #stg_order_payments

        WHERE LEN(order_id) = 32
          AND payment_sequential_int > 0

        GROUP BY order_id;


        --------------------------------------------------
        -- 4. Identify duplicates and validate records
        --------------------------------------------------

        IF OBJECT_ID('tempdb..#classified_order_payments') IS NOT NULL
            DROP TABLE #classified_order_payments;

        ;WITH duplicate_check AS
        (
            SELECT
                *,

                COUNT(*) OVER
                (
                    PARTITION BY order_id, payment_sequential_int
                ) AS duplicate_count

            FROM #stg_order_payments
        ),

        validation AS
        (
            SELECT
                d.*,

                s.min_sequence,
                s.max_sequence,
                s.sequence_count,

                CASE
                    WHEN s.min_sequence = 1
                     AND s.max_sequence = s.sequence_count
                        THEN 1
                    ELSE 0
                END AS is_payment_sequence_valid

            FROM duplicate_check d

            LEFT JOIN #payment_sequence_stats s
                ON d.order_id = s.order_id
        )

        SELECT
            *,

            NULLIF
            (
                CONCAT_WS('; ',

                    -- Validate order_id
                    CASE
                        WHEN order_id IS NULL
                            THEN 'Missing order_id'

                        WHEN LEN(order_id) <> 32
                            THEN 'Invalid order_id length'

                        WHEN order_id LIKE '%[^a-fA-F0-9]%'
                            THEN 'Invalid order_id format'
                    END,

                    -- Validate order reference
                    CASE
                        WHEN order_id IS NOT NULL
                         AND LEN(order_id) = 32
                         AND order_id NOT LIKE '%[^a-fA-F0-9]%'
                         AND NOT EXISTS
                         (
                             SELECT 1
                             FROM silver.orders o
                             WHERE o.order_id = validation.order_id
                         )
                            THEN 'Order_id does not exist in Silver orders'
                    END,

                    -- Validate payment_sequential
                    CASE
                        WHEN payment_sequential IS NULL
                            THEN 'Missing payment_sequential'

                        WHEN payment_sequential_int IS NULL
                            THEN 'Invalid payment_sequential'

                        WHEN payment_sequential_int <= 0
                            THEN 'Payment_sequential must be greater than 0'
                    END,

                    -- Validate payment_type
                    CASE
                        WHEN payment_type IS NULL
                            THEN 'Missing payment_type'

                        WHEN payment_type NOT IN
                        (
                            'credit_card',
                            'boleto',
                            'voucher',
                            'debit_card',
                            'not_defined'
                        )
                            THEN 'Invalid payment_type'
                    END,

                    -- Validate payment_installments
                    CASE
                        WHEN payment_installments IS NULL
                            THEN 'Missing payment_installments'

                        WHEN payment_installments_int IS NULL
                            THEN 'Invalid payment_installments'

                        WHEN payment_installments_int < 0
                            THEN 'Payment_installments cannot be negative'
                    END,

                    -- Validate payment_value
                    CASE
                        WHEN payment_value IS NULL
                            THEN 'Missing payment_value'

                        WHEN payment_value_decimal IS NULL
                            THEN 'Invalid payment_value'

                        WHEN payment_value_decimal < 0
                            THEN 'Payment_value cannot be negative'
                    END,

                    -- Validate duplicate payment records
                    CASE
                        WHEN duplicate_count > 1
                            THEN 'Duplicate order_id and payment_sequential'
                    END

                ),
                ''
            ) AS rejection_reason

        INTO #classified_order_payments

        FROM validation;


        --------------------------------------------------
        -- 5. Insert rejected records
        --------------------------------------------------

        INSERT INTO silver.order_payments_rejects
        (
            order_id,
            payment_sequential,
            payment_type,
            payment_installments,
            payment_value,
            rejection_reason
        )

        SELECT
            raw_order_id,
            raw_payment_sequential,
            raw_payment_type,
            raw_payment_installments,
            raw_payment_value,
            rejection_reason

        FROM #classified_order_payments

        WHERE rejection_reason IS NOT NULL;

        SET @rejected_rows = @@ROWCOUNT;


        --------------------------------------------------
        -- 6. Count credit-card installment corrections
        --------------------------------------------------

        SELECT
            @corrected_rows = COUNT(*)

        FROM #classified_order_payments

        WHERE rejection_reason IS NULL
          AND payment_type = 'credit_card'
          AND payment_installments_int = 0;


        --------------------------------------------------
        -- 7. Insert valid records into Silver
        --------------------------------------------------

        INSERT INTO silver.order_payments
        (
            order_id,
            payment_sequential,
            payment_type,
            payment_installments,
            payment_value,
            is_payment_sequence_valid
        )

        SELECT
            order_id,

            payment_sequential_int,

            payment_type,

            -- Silver transformation:
            -- Correct zero installments for credit-card
            -- payments to 1. Bronze remains unchanged.
            CASE
                WHEN payment_type = 'credit_card'
                 AND payment_installments_int = 0
                    THEN 1
                ELSE payment_installments_int
            END,

            payment_value_decimal,

            is_payment_sequence_valid

        FROM #classified_order_payments

        WHERE rejection_reason IS NULL;

        SET @inserted_rows = @@ROWCOUNT;


        --------------------------------------------------
        -- 8. Drop temporary tables
        --------------------------------------------------

        DROP TABLE #classified_order_payments;
        DROP TABLE #payment_sequence_stats;
        DROP TABLE #stg_order_payments;


        --------------------------------------------------
        -- 9. Commit transaction
        --------------------------------------------------

        COMMIT TRANSACTION;


        --------------------------------------------------
        -- 10. Execution statistics
        --------------------------------------------------

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);

        PRINT '=============================================';
        PRINT 'Order Payments Load Completed Successfully';
        PRINT '=============================================';
        PRINT 'Inserted rows: ' + CAST(@inserted_rows AS VARCHAR(20));
        PRINT 'Rejected rows: ' + CAST(@rejected_rows AS VARCHAR(20));
        PRINT 'Corrected installment rows: ' + CAST(@corrected_rows AS VARCHAR(20));
        PRINT 'Start time: ' + CONVERT(VARCHAR(30), @start_time, 121);
        PRINT 'End time: ' + CONVERT(VARCHAR(30), @end_time, 121);
        PRINT 'Duration (seconds): ' + CAST(@duration_seconds AS VARCHAR(20));
        PRINT 'Duration (milliseconds): ' + CAST(@duration_ms AS VARCHAR(20));
        PRINT '=============================================';

    END TRY

    BEGIN CATCH

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);

        PRINT '=============================================';
        PRINT 'ERROR OCCURRED DURING ORDER PAYMENTS LOAD';
        PRINT 'Error message: ' + ERROR_MESSAGE();
        PRINT 'Error number: ' + CAST(ERROR_NUMBER() AS VARCHAR(20));
        PRINT 'Duration (seconds): ' + CAST(@duration_seconds AS VARCHAR(20));
        PRINT 'Duration (milliseconds): ' + CAST(@duration_ms AS VARCHAR(20));
        PRINT '=============================================';

        THROW;

    END CATCH;

END;
GO
