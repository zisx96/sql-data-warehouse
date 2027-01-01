
/*
===============================================================================
Stored Procedure: silver.load_order_payments
===============================================================================

Purpose:
    Load cleansed and validated payment records from Bronze into Silver.

Source:
    bronze.order_payments

Targets:
    silver.order_payments
    silver.order_payments_rejects

Processing:
    1. Capture procedure execution start time.
    2. Begin transaction and perform a full refresh.
    3. Extract raw Bronze records while preserving original values.
    4. Standardize and convert payment records.
    5. Calculate payment sequence statistics for each order.
    6. Identify duplicate records and validate payment attributes.
    7. Validate order references against Silver orders.
    8. Generate rejection reasons for invalid records.
    9. Insert rejected records with original source values.
   10. Identify payment installment corrections.
   11. Insert valid records into Silver.
   12. Capture inserted, rejected, and corrected record counts.
   13. Commit transaction and display execution summary.

Validation Rules:
    - order_id must be a valid 32-character hexadecimal identifier.
    - order_id must exist in silver.orders.
    - payment_sequential must be a positive integer.
    - payment_type must be an accepted payment type.
    - payment_installments must be a valid non-negative integer.
    - payment_value must be a valid non-negative decimal.
    - (order_id, payment_sequential) must be unique.

Business Rules:
    - Payment sequence anomalies are retained in Silver.
    - payment_type = 'not_defined' is retained.
    - payment_value = 0 is retained.
    - Zero installments for credit-card payments are corrected
      to 1 in Silver.
    - Original Bronze data remains unchanged.

Error Handling:
    - XACT_ABORT ensures transaction safety.
    - TRY...CATCH handles errors.
    - THROW returns the original error to the caller.

Load Strategy:
    Full Refresh
===============================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_order_payments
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
    DECLARE @inserted_rows BIGINT = 0;
    DECLARE @rejected_rows BIGINT = 0;
    DECLARE @corrected_rows BIGINT = 0;


    BEGIN TRY


        /*
        -----------------------------------------------------------------------
        STEP 1: FULL REFRESH
        -----------------------------------------------------------------------
        Remove existing Silver and rejected records before loading
        the latest complete Bronze dataset.
        */

        BEGIN TRANSACTION;

        TRUNCATE TABLE silver.order_payments;
        TRUNCATE TABLE silver.order_payments_rejects;


        /*
        -----------------------------------------------------------------------
        STEP 2: EXTRACT AND STANDARDIZE BRONZE DATA
        -----------------------------------------------------------------------
        Preserve original source values for rejection traceability.

        Transformations:
            - TRIM(): Remove leading and trailing spaces.
            - NULLIF(): Convert empty strings into NULL.
            - LOWER(): Standardize payment type casing.
            - TRY_CONVERT(): Safely convert values into appropriate
              SQL Server data types.
        */

        DROP TABLE IF EXISTS #stg_order_payments;

        SELECT
            -- Preserve original Bronze values
            CONVERT(VARCHAR(50), bp.order_id) AS raw_order_id,
            CONVERT(VARCHAR(50), bp.payment_sequential) AS raw_payment_sequential,
            CONVERT(VARCHAR(50), bp.payment_type) AS raw_payment_type,
            CONVERT(VARCHAR(50), bp.payment_installments) AS raw_payment_installments,
            CONVERT(VARCHAR(50), bp.payment_value) AS raw_payment_value,

            -- Standardize values
            NULLIF(TRIM(bp.order_id), '') AS order_id,
            NULLIF(TRIM(bp.payment_sequential), '') AS payment_sequential,
            NULLIF(LOWER(TRIM(bp.payment_type)), '') AS payment_type,
            NULLIF(TRIM(bp.payment_installments), '') AS payment_installments,
            NULLIF(TRIM(bp.payment_value), '') AS payment_value,

            -- Convert values
            TRY_CONVERT(
                INT,
                NULLIF(TRIM(bp.payment_sequential), '')
            ) AS payment_sequential_int,

            TRY_CONVERT(
                INT,
                NULLIF(TRIM(bp.payment_installments), '')
            ) AS payment_installments_int,

            TRY_CONVERT(
                DECIMAL(10,2),
                NULLIF(TRIM(bp.payment_value), '')
            ) AS payment_value_decimal

        INTO #stg_order_payments
        FROM bronze.order_payments bp;


        -- Calculate total source records

        SELECT
            @total_records = COUNT_BIG(*)
        FROM #stg_order_payments;


        /*
        -----------------------------------------------------------------------
        STEP 3: CALCULATE PAYMENT SEQUENCE STATISTICS
        -----------------------------------------------------------------------
        Evaluate payment sequence numbers independently for each order.

        A valid sequence should start at 1 and remain continuous
        (1, 2, 3, ...).

        Sequence anomalies are retained in Silver and classified
        using is_payment_sequence_valid.
        */

        DROP TABLE IF EXISTS #payment_sequence_stats;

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


        /*
        -----------------------------------------------------------------------
        STEP 4: IDENTIFY DUPLICATES AND VALIDATE RECORDS
        -----------------------------------------------------------------------
        duplicate_count:
            Identifies records sharing the same order_id
            and payment_sequential.

        is_payment_sequence_valid:
            Indicates whether payment sequence numbers start at 1
            and remain continuous.

        CONCAT_WS:
            Combines all applicable rejection reasons.
        */

        DROP TABLE IF EXISTS #classified_order_payments;

        ;WITH duplicate_check AS
        (
            SELECT
                *,

                COUNT(*) OVER
                (
                    PARTITION BY
                        order_id,
                        payment_sequential_int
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
                CONCAT_WS(
                    '; ',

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


        /*
        -----------------------------------------------------------------------
        STEP 5: INSERT REJECTED RECORDS
        -----------------------------------------------------------------------
        Insert invalid and duplicate records into the rejected table,
        preserving original Bronze values.
        */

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


        /*
        -----------------------------------------------------------------------
        STEP 6: IDENTIFY CREDIT-CARD INSTALLMENT CORRECTIONS
        -----------------------------------------------------------------------
        Count valid credit-card records with zero installments.

        Business transformation:
            Correct payment_installments from 0 to 1 during
            the Silver loading process.
            Original Bronze data remains unchanged.
        */

        SELECT
            @corrected_rows = COUNT_BIG(*)

        FROM #classified_order_payments

        WHERE rejection_reason IS NULL
          AND payment_type = 'credit_card'
          AND payment_installments_int = 0;


        /*
        -----------------------------------------------------------------------
        STEP 7: LOAD VALID RECORDS INTO SILVER
        -----------------------------------------------------------------------
        Insert records that pass all validation rules.

        Apply the documented credit-card installment correction.
        Retain payment sequence anomalies with their validity flag.
        */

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

            -- Silver transformation: Correct zero installments to 1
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


        /*
        -----------------------------------------------------------------------
        STEP 8: CLEAN UP TEMPORARY TABLES
        -----------------------------------------------------------------------
        Remove temporary staging tables after processing.
        */

        DROP TABLE IF EXISTS #classified_order_payments;
        DROP TABLE IF EXISTS #payment_sequence_stats;
        DROP TABLE IF EXISTS #stg_order_payments;


        /*
        -----------------------------------------------------------------------
        STEP 9: COMMIT TRANSACTION
        -----------------------------------------------------------------------
        Commit all changes after successful processing.
        */

        COMMIT TRANSACTION;


        /*
        -----------------------------------------------------------------------
        STEP 10: EXECUTION SUMMARY
        -----------------------------------------------------------------------
        */

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        PRINT '=============================================================';
        PRINT 'SILVER ORDER PAYMENTS LOAD COMPLETED SUCCESSFULLY';
        PRINT '=============================================================';

        PRINT 'Total Records       : ' + CAST(@total_records AS VARCHAR(20));
        PRINT 'Inserted Records    : ' + CAST(@inserted_rows AS VARCHAR(20));
        PRINT 'Rejected Records    : ' + CAST(@rejected_rows AS VARCHAR(20));
        PRINT 'Corrected Records   : ' + CAST(@corrected_rows AS VARCHAR(20));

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


        DROP TABLE IF EXISTS #classified_order_payments;
        DROP TABLE IF EXISTS #payment_sequence_stats;
        DROP TABLE IF EXISTS #stg_order_payments;


        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        PRINT '=============================================================';
        PRINT 'SILVER ORDER PAYMENTS LOAD FAILED';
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
