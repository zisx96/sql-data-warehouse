/*
===============================================================================
Stored Procedure: silver.load_customers
===============================================================================

Purpose:
    Load cleansed and validated customer records from Bronze into Silver.

Source:
    bronze.customers

Targets:
    silver.customers
    silver.customers_rejected

Processing:
    1. Capture procedure execution start time.
    2. Begin transaction.
    3. Perform full refresh of Silver tables.
    4. Standardize Bronze data using temporary staging.
    5. Identify invalid and duplicate records.
    6. Insert rejected records with rejection reasons.
    7. Insert valid records into Silver.
    8. Capture load statistics.
    9. Commit transaction and display execution summary.

Error Handling:
    - XACT_ABORT ensures runtime errors terminate and roll back
      the transaction.
    - TRY...CATCH handles errors.
    - THROW returns the original error to the caller.

Load Strategy:
    Full Refresh

===============================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_customers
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
    DECLARE @inserted_records INT = 0;
    DECLARE @rejected_records INT = 0;

    -- Capture procedure execution start time
    SET @start_time = SYSDATETIME();

    BEGIN TRY

        -- Start transaction to ensure atomic loading
        BEGIN TRANSACTION;

        /*
        -----------------------------------------------------------------------
        STEP 1: FULL REFRESH
        -----------------------------------------------------------------------
        */

        TRUNCATE TABLE silver.customers;
        TRUNCATE TABLE silver.customers_rejected;


        /*
        -----------------------------------------------------------------------
        STEP 2: DATA STANDARDIZATION
        -----------------------------------------------------------------------
        */

        DROP TABLE IF EXISTS #staged_customers;

        SELECT
            NULLIF(TRIM(customer_id), '') AS customer_id,
            NULLIF(TRIM(customer_unique_id), '') AS customer_unique_id,
            NULLIF(TRIM(customer_zip_code_prefix), '') AS zip_code,
            NULLIF(TRIM(customer_city), '') AS customer_city,
            NULLIF(UPPER(TRIM(customer_state)), '') AS customer_state

        INTO #staged_customers
        FROM bronze.customers;


        /*
        -----------------------------------------------------------------------
        STEP 3: DUPLICATE CLASSIFICATION
        -----------------------------------------------------------------------
        */

        DROP TABLE IF EXISTS #validated_customers;

        SELECT
            *,

            COUNT(*) OVER (
                PARTITION BY customer_id
            ) AS id_count,

            COUNT(*) OVER (
                PARTITION BY
                    customer_id,
                    customer_unique_id,
                    zip_code,
                    customer_city,
                    customer_state
            ) AS exact_count,

            ROW_NUMBER() OVER (
                PARTITION BY
                    customer_id,
                    customer_unique_id,
                    zip_code,
                    customer_city,
                    customer_state
                ORDER BY customer_id
            ) AS exact_row_number

        INTO #validated_customers
        FROM #staged_customers;


        /*
        -----------------------------------------------------------------------
        STEP 4: REJECT INVALID AND DUPLICATE RECORDS
        -----------------------------------------------------------------------
        */

        INSERT INTO silver.customers_rejected
        (
            customer_id,
            customer_unique_id,
            customer_zip_code_prefix,
            customer_city,
            customer_state,
            rejection_reason
        )

        SELECT
            customer_id,
            customer_unique_id,
            zip_code,
            customer_city,
            customer_state,

            CASE
                WHEN customer_id IS NULL
                    THEN 'Missing customer_id'

                WHEN LEN(customer_id) <> 32
                    THEN 'Invalid customer_id length'

                WHEN customer_unique_id IS NULL
                    THEN 'Missing customer_unique_id'

                WHEN LEN(customer_unique_id) <> 32
                    THEN 'Invalid customer_unique_id length'

                WHEN zip_code IS NULL
                    THEN 'Missing ZIP code'

                WHEN LEN(zip_code) <> 5
                     OR zip_code LIKE '%[^0-9]%'
                    THEN 'Invalid ZIP code'

                WHEN customer_city IS NULL
                    THEN 'Missing customer city'

                WHEN customer_state IS NULL
                    THEN 'Missing customer state'

                WHEN LEN(customer_state) <> 2
                    THEN 'Invalid customer state length'

                WHEN id_count > exact_count
                    THEN 'Conflicting duplicate customer_id'

                WHEN exact_row_number > 1
                    THEN 'Exact duplicate record'

            END AS rejection_reason

        FROM #validated_customers

        WHERE
            customer_id IS NULL
            OR LEN(customer_id) <> 32

            OR customer_unique_id IS NULL
            OR LEN(customer_unique_id) <> 32

            OR zip_code IS NULL
            OR LEN(zip_code) <> 5
            OR zip_code LIKE '%[^0-9]%'

            OR customer_city IS NULL

            OR customer_state IS NULL
            OR LEN(customer_state) <> 2

            OR id_count > exact_count
            OR exact_row_number > 1;


        /*
        -----------------------------------------------------------------------
        STEP 5: LOAD VALID RECORDS INTO SILVER
        -----------------------------------------------------------------------
        */

        INSERT INTO silver.customers
        (
            customer_id,
            customer_unique_id,
            customer_zip_code_prefix,
            customer_city,
            customer_state
        )

        SELECT
            customer_id,
            customer_unique_id,
            zip_code,
            customer_city,
            customer_state

        FROM #validated_customers

        WHERE
            customer_id IS NOT NULL
            AND LEN(customer_id) = 32

            AND customer_unique_id IS NOT NULL
            AND LEN(customer_unique_id) = 32

            AND zip_code IS NOT NULL
            AND LEN(zip_code) = 5
            AND zip_code NOT LIKE '%[^0-9]%'

            AND customer_city IS NOT NULL

            AND customer_state IS NOT NULL
            AND LEN(customer_state) = 2

            AND id_count = exact_count
            AND exact_row_number = 1;


        /*
        -----------------------------------------------------------------------
        STEP 6: CAPTURE LOAD STATISTICS
        -----------------------------------------------------------------------
        */

        SELECT @total_records = COUNT(*)
        FROM #staged_customers;

        SET @inserted_records = @@ROWCOUNT;

        SELECT @inserted_records = COUNT(*)
        FROM silver.customers;

        SELECT @rejected_records = COUNT(*)
        FROM silver.customers_rejected;


        /*
        -----------------------------------------------------------------------
        STEP 7: CLEAN UP TEMPORARY TABLES
        -----------------------------------------------------------------------
        */

        DROP TABLE IF EXISTS #validated_customers;
        DROP TABLE IF EXISTS #staged_customers;


        /*
        -----------------------------------------------------------------------
        STEP 8: COMMIT TRANSACTION
        -----------------------------------------------------------------------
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
        PRINT 'SILVER CUSTOMERS LOAD COMPLETED SUCCESSFULLY';
        PRINT '=============================================================';

        PRINT 'Total Records       : ' + CAST(@total_records AS VARCHAR(20));
        PRINT 'Inserted Records    : ' + CAST(@inserted_records AS VARCHAR(20));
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

        DROP TABLE IF EXISTS #validated_customers;
        DROP TABLE IF EXISTS #staged_customers;

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        PRINT '=============================================================';
        PRINT 'SILVER CUSTOMERS LOAD FAILED';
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
