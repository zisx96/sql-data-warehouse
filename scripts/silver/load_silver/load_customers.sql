/*
    =========================================================
    Stored Procedure: silver.load_customers
    =========================================================
    Purpose:
        Load cleansed and validated customer records
        from Bronze into Silver.

    Processing:
        1. Capture procedure start time.
        2. Begin transaction.
        3. Perform full refresh of Silver tables.
        4. Standardize Bronze data using temporary staging.
        5. Identify invalid and duplicate records.
        6. Insert rejected records with rejection reasons.
        7. Insert valid records into Silver.
        8. Commit transaction.
        9. Capture end time and execution duration.

    Error Handling:
        - XACT_ABORT ensures runtime errors terminate
          and roll back the transaction.
        - TRY...CATCH handles errors.
        - THROW returns the original error to the caller.

    Load Strategy:
        Full Refresh
    =========================================================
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

    -- Capture procedure execution start time
    SET @start_time = SYSDATETIME();

    BEGIN TRY

        -- Start transaction to ensure atomic loading
        BEGIN TRANSACTION;

        PRINT 'Starting Silver Customers Load';
        PRINT 'Start Time: ' + CONVERT(VARCHAR(23), @start_time, 121);

        /*
        ---------------------------------------------------------
        STEP 1: FULL REFRESH
        ---------------------------------------------------------
        Remove existing Silver records before loading
        the latest complete Bronze dataset.

        Rejected records are also cleared because this
        procedure performs a full refresh.
        */

        TRUNCATE TABLE silver.customers;
        TRUNCATE TABLE silver.customers_rejected;


        /*
        ---------------------------------------------------------
        STEP 2: DATA STANDARDIZATION
        ---------------------------------------------------------
        Create a temporary staging table from Bronze.

        Transformations:
        - TRIM(): Remove leading and trailing spaces.
        - NULLIF(): Convert empty strings into NULL.
        - UPPER(): Standardize state abbreviations.

        Bronze remains unchanged because all transformations
        happen in the temporary staging table.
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
        ---------------------------------------------------------
        STEP 3: DUPLICATE CLASSIFICATION
        ---------------------------------------------------------
        Identify duplicate customer IDs and exact duplicate rows.

        id_count:
            Total records sharing the same customer_id.

        exact_count:
            Total records sharing the same customer_id
            and all other customer attributes.

        exact_row_number:
            Assigns a sequence number to exact duplicate rows.
            The first occurrence is retained.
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
        ---------------------------------------------------------
        STEP 4: REJECT INVALID AND DUPLICATE RECORDS
        ---------------------------------------------------------
        Records failing validation are inserted into the
        rejected table along with a rejection reason.

        Validation rules:
        - customer_id must be present and 32 characters.
        - customer_unique_id must be present and 32 characters.
        - ZIP code must contain exactly 5 numeric characters.
        - Customer city must be present.
        - Customer state must be present and 2 characters.
        - Conflicting customer IDs are rejected.
        - Redundant exact duplicates are rejected.

        CASE returns the first matching rejection reason.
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
        ---------------------------------------------------------
        STEP 5: LOAD VALID RECORDS INTO SILVER
        ---------------------------------------------------------
        Insert only records that pass all validation rules.

        Duplicate handling:
        - Conflicting customer IDs are excluded.
        - Exact duplicate copies are excluded.
        - Only the first occurrence of an exact record
          is retained.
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
        ---------------------------------------------------------
        STEP 6: CLEAN UP TEMPORARY TABLES
        ---------------------------------------------------------
        Remove temporary staging tables after processing.
        SQL Server also automatically drops local temporary
        tables when the procedure/session ends.
        */

        DROP TABLE IF EXISTS #validated_customers;
        DROP TABLE IF EXISTS #staged_customers;


        /*
        ---------------------------------------------------------
        STEP 7: COMMIT TRANSACTION
        ---------------------------------------------------------
        Commit all changes only after successful processing.

        If an error occurs before this point, the CATCH block
        rolls back the transaction.
        */

        COMMIT TRANSACTION;


        /*
        ---------------------------------------------------------
        STEP 8: EXECUTION TIME CALCULATION
        ---------------------------------------------------------
        Capture the procedure completion time.

        DATEDIFF:
            Calculate elapsed time in seconds.

        DATEDIFF_BIG:
            Calculate elapsed time in milliseconds.
        */

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        -- Display successful execution details
        PRINT 'Silver Customers Load Completed Successfully';
        PRINT 'End Time: ' + CONVERT(VARCHAR(23), @end_time, 121);
        PRINT 'Duration: ' + CAST(@duration_seconds AS VARCHAR(20)) + ' seconds';
        PRINT 'Duration: ' + CAST(@duration_ms AS VARCHAR(20)) + ' milliseconds';

    END TRY

    BEGIN CATCH

        /*
        ---------------------------------------------------------
        ERROR HANDLING
        ---------------------------------------------------------
        Roll back the transaction if it is still active.

        Capture the end time even when execution fails.
        THROW preserves and returns the original SQL error.
        */

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        -- Display failure details
        PRINT 'Silver Customers Load Failed';
        PRINT 'End Time: ' + CONVERT(VARCHAR(23), @end_time, 121);
        PRINT 'Duration: ' + CAST(@duration_seconds AS VARCHAR(20)) + ' seconds';
        PRINT 'Duration: ' + CAST(@duration_ms AS VARCHAR(20)) + ' milliseconds';

        -- Re-throw the original error to the caller
        THROW;

    END CATCH;

END;
GO
