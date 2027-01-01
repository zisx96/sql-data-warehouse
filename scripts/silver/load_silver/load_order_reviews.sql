
/*
===============================================================================
Stored Procedure: silver.load_order_reviews
===============================================================================

Purpose:
    Load cleansed and validated order review records from Bronze into Silver.

Source:
    bronze.order_reviews

Targets:
    silver.order_reviews
    silver.order_reviews_rejects

Processing:
    1. Capture procedure execution start time.
    2. Begin transaction.
    3. Extract raw Bronze records while preserving original values.
    4. Standardize review IDs, order IDs, and optional comment fields.
    5. Convert review scores and timestamps into appropriate data types.
    6. Identify duplicate (review_id, order_id) combinations.
    7. Validate identifiers, order references, scores, and timestamps.
    8. Generate rejection reasons for invalid records.
    9. Perform a full refresh of the rejected records table.
   10. Perform a full refresh of the Silver records table.
   11. Capture total, valid, and rejected record counts.
   12. Commit transaction and display execution summary.

Validation Rules:
    - review_id and order_id must be valid 32-character hexadecimal IDs.
    - order_id must exist in silver.orders.
    - review_score must be between 1 and 5.
    - Review timestamps must be valid.
    - Answer timestamp cannot be earlier than creation date.
    - (review_id, order_id) must be unique.
    - Review comments are optional.

Error Handling:
    - XACT_ABORT ensures transaction safety.
    - TRY...CATCH handles errors.
    - THROW returns the original error to the caller.

Load Strategy:
    Full Refresh
===============================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_order_reviews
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
    DECLARE @valid_records BIGINT = 0;
    DECLARE @rejected_records BIGINT = 0;


    BEGIN TRY


        /*
        -----------------------------------------------------------------------
        STEP 1: EXTRACT AND STANDARDIZE BRONZE DATA
        -----------------------------------------------------------------------
        Preserve original source values for rejection traceability.

        Transformations:
            - TRIM(): Remove leading and trailing spaces.
            - NULLIF(): Convert empty strings into NULL.
            - TRY_CONVERT(): Safely convert values into appropriate
              SQL Server data types.
        */

        BEGIN TRANSACTION;


        DROP TABLE IF EXISTS #stg_order_reviews;

        SELECT
            -- Preserve original Bronze values
            CONVERT(VARCHAR(50), review_id) AS raw_review_id,
            CONVERT(VARCHAR(50), order_id) AS raw_order_id,
            CONVERT(VARCHAR(50), review_score) AS raw_review_score,
            CONVERT(VARCHAR(500), review_comment_title) AS raw_review_comment_title,
            CONVERT(VARCHAR(1000), review_comment_message) AS raw_review_comment_message,
            CONVERT(VARCHAR(50), review_creation_date) AS raw_review_creation_date,
            CONVERT(VARCHAR(50), review_answer_timestamp) AS raw_review_answer_timestamp,

            -- Standardize identifiers and optional text fields
            NULLIF(TRIM(review_id), '') AS review_id,
            NULLIF(TRIM(order_id), '') AS order_id,
            NULLIF(TRIM(review_comment_title), '') AS review_comment_title,
            NULLIF(TRIM(review_comment_message), '') AS review_comment_message,

            -- Convert source values into appropriate data types
            TRY_CONVERT(
                INT,
                NULLIF(TRIM(review_score), '')
            ) AS review_score_int,

            TRY_CONVERT(
                DATETIME2(3),
                NULLIF(TRIM(review_creation_date), '')
            ) AS review_creation_date_dt,

            TRY_CONVERT(
                DATETIME2(3),
                NULLIF(TRIM(review_answer_timestamp), '')
            ) AS review_answer_timestamp_dt

        INTO #stg_order_reviews
        FROM bronze.order_reviews;


        /*
        -----------------------------------------------------------------------
        STEP 2: IDENTIFY DUPLICATE COMPOSITE KEYS
        -----------------------------------------------------------------------
        Identify records sharing the same review_id and order_id.

        All records belonging to a duplicated composite key are rejected.
        */

        DROP TABLE IF EXISTS #validated_order_reviews;

        SELECT
            *,

            COUNT(*) OVER
            (
                PARTITION BY
                    review_id,
                    order_id
            ) AS duplicate_count

        INTO #validated_order_reviews
        FROM #stg_order_reviews;


        /*
        -----------------------------------------------------------------------
        STEP 3: VALIDATE RECORDS AND GENERATE REJECTION REASONS
        -----------------------------------------------------------------------
        Validate identifiers, order references, review scores,
        timestamps, and duplicate composite keys.

        CONCAT_WS:
            Combines all applicable rejection reasons.
        */

        DROP TABLE IF EXISTS #final_order_reviews;

        SELECT
            *,

            CONCAT_WS(
                '; ',

                -- Validate review_id
                CASE
                    WHEN review_id IS NULL
                        THEN 'Missing review_id'

                    WHEN LEN(review_id) <> 32
                        THEN 'Invalid review_id length'

                    WHEN PATINDEX(
                        '%[^0-9a-f]%',
                        review_id COLLATE Latin1_General_100_BIN2
                    ) > 0
                        THEN 'Invalid review_id format'
                END,

                -- Validate order_id
                CASE
                    WHEN order_id IS NULL
                        THEN 'Missing order_id'

                    WHEN LEN(order_id) <> 32
                        THEN 'Invalid order_id length'

                    WHEN PATINDEX(
                        '%[^0-9a-f]%',
                        order_id COLLATE Latin1_General_100_BIN2
                    ) > 0
                        THEN 'Invalid order_id format'

                    -- Validate order reference
                    WHEN LEN(order_id) = 32
                     AND PATINDEX(
                        '%[^0-9a-f]%',
                        order_id COLLATE Latin1_General_100_BIN2
                     ) = 0
                     AND NOT EXISTS
                     (
                        SELECT 1
                        FROM silver.orders o
                        WHERE o.order_id = v.order_id
                     )
                        THEN 'Order ID does not exist in silver.orders'
                END,

                -- Validate review_score
                CASE
                    WHEN review_score_int IS NULL
                        THEN 'Missing or invalid review_score'

                    WHEN review_score_int NOT BETWEEN 1 AND 5
                        THEN 'Review score must be between 1 and 5'
                END,

                -- Validate review_creation_date
                CASE
                    WHEN review_creation_date_dt IS NULL
                        THEN 'Missing or invalid review_creation_date'
                END,

                -- Validate review_answer_timestamp
                CASE
                    WHEN review_answer_timestamp_dt IS NULL
                        THEN 'Missing or invalid review_answer_timestamp'
                END,

                -- Validate timestamp sequence
                CASE
                    WHEN review_creation_date_dt IS NOT NULL
                     AND review_answer_timestamp_dt IS NOT NULL
                     AND review_answer_timestamp_dt < review_creation_date_dt
                        THEN 'Answer timestamp is before creation date'
                END,

                -- Validate duplicate composite key
                CASE
                    WHEN duplicate_count > 1
                        THEN 'Duplicate review_id and order_id combination'
                END

            ) AS rejection_reason

        INTO #final_order_reviews
        FROM #validated_order_reviews v;


        /*
        -----------------------------------------------------------------------
        STEP 4: INSERT REJECTED RECORDS
        -----------------------------------------------------------------------
        Perform a full refresh of the rejected table.

        Insert rejected records while preserving their original
        Bronze source values and associated rejection reasons.
        */

        TRUNCATE TABLE silver.order_reviews_rejects;

        INSERT INTO silver.order_reviews_rejects
        (
            review_id,
            order_id,
            review_score,
            review_comment_title,
            review_comment_message,
            review_creation_date,
            review_answer_timestamp,
            rejection_reason
        )

        SELECT
            raw_review_id,
            raw_order_id,
            raw_review_score,
            raw_review_comment_title,
            raw_review_comment_message,
            raw_review_creation_date,
            raw_review_answer_timestamp,
            rejection_reason

        FROM #final_order_reviews
        WHERE rejection_reason <> '';

        SET @rejected_records = @@ROWCOUNT;


        /*
        -----------------------------------------------------------------------
        STEP 5: LOAD VALID RECORDS INTO SILVER
        -----------------------------------------------------------------------
        Perform a full refresh of the Silver table.

        Insert records that pass all validation rules.
        Optional review comments are retained as NULL when unavailable.
        */

        TRUNCATE TABLE silver.order_reviews;

        INSERT INTO silver.order_reviews
        (
            review_id,
            order_id,
            review_score,
            review_comment_title,
            review_comment_message,
            review_creation_date,
            review_answer_timestamp
        )

        SELECT
            review_id,
            order_id,
            review_score_int,
            review_comment_title,
            review_comment_message,
            review_creation_date_dt,
            review_answer_timestamp_dt

        FROM #final_order_reviews
        WHERE rejection_reason = '';

        SET @valid_records = @@ROWCOUNT;


        /*
        -----------------------------------------------------------------------
        STEP 6: CAPTURE LOAD STATISTICS
        -----------------------------------------------------------------------
        Calculate the total number of source records processed.
        */

        SELECT
            @total_records = COUNT_BIG(*)
        FROM #stg_order_reviews;


        /*
        -----------------------------------------------------------------------
        STEP 7: CLEAN UP TEMPORARY TABLES
        -----------------------------------------------------------------------
        Remove temporary staging and validation tables.
        */

        DROP TABLE IF EXISTS #final_order_reviews;
        DROP TABLE IF EXISTS #validated_order_reviews;
        DROP TABLE IF EXISTS #stg_order_reviews;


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
        PRINT 'SILVER ORDER REVIEWS LOAD COMPLETED SUCCESSFULLY';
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


        DROP TABLE IF EXISTS #final_order_reviews;
        DROP TABLE IF EXISTS #validated_order_reviews;
        DROP TABLE IF EXISTS #stg_order_reviews;


        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        PRINT '=============================================================';
        PRINT 'SILVER ORDER REVIEWS LOAD FAILED';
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
