/*
===============================================================================
    Stored Procedure: silver.load_order_reviews
===============================================================================
    Purpose:
        Loads and transforms order review data from the Bronze layer
        into the Silver layer.

    Processing Steps:
        1. Extracts raw records from bronze.order_reviews.
        2. Standardizes review IDs, order IDs, and optional comment fields.
        3. Converts review scores and timestamps into appropriate data types.
        4. Validates IDs, review scores, timestamps, and order references.
        5. Identifies duplicate composite keys (review_id, order_id).
        6. Inserts invalid records into silver.order_reviews_rejects
           with rejection reasons.
        7. Inserts valid records into silver.order_reviews.
        8. Performs a full refresh of Silver and rejected records.
        9. Tracks execution time and prints load statistics.

    Data Quality Rules:
        - review_id and order_id must be valid 32-character hexadecimal IDs.
        - The referenced order_id must exist in silver.orders.
        - review_score must be between 1 and 5.
        - Review timestamps must be valid and chronologically consistent.
        - The combination of review_id and order_id must be unique.
        - Review comments are optional and can contain NULL values.

    Parameters:
        None.

    Usage:
        EXEC silver.load_order_reviews;

===============================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_order_reviews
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
    DECLARE @total_records INT;
    DECLARE @valid_records INT;
    DECLARE @rejected_records INT;

    -- Capture procedure execution start time
    SET @start_time = SYSDATETIME();

    BEGIN TRY

        BEGIN TRANSACTION;

        ------------------------------------------------------------
        -- 1. Extract and standardize Bronze data into staging
        ------------------------------------------------------------

        SELECT
            -- Preserve raw source values for rejected records
            CONVERT(VARCHAR(50), review_id) AS raw_review_id,
            CONVERT(VARCHAR(50), order_id) AS raw_order_id,
            CONVERT(VARCHAR(50), review_score) AS raw_review_score,
            CONVERT(VARCHAR(500), review_comment_title) AS raw_review_comment_title,
            CONVERT(VARCHAR(1000), review_comment_message) AS raw_review_comment_message,
            CONVERT(VARCHAR(50), review_creation_date) AS raw_review_creation_date,
            CONVERT(VARCHAR(50), review_answer_timestamp) AS raw_review_answer_timestamp,

            -- Standardize IDs and optional text fields
            NULLIF(TRIM(review_id), '') AS review_id,
            NULLIF(TRIM(order_id), '') AS order_id,

            NULLIF(TRIM(review_comment_title), '') AS review_comment_title,
            NULLIF(TRIM(review_comment_message), '') AS review_comment_message,

            -- Convert source values into appropriate data types
            TRY_CONVERT(INT, NULLIF(TRIM(review_score), ''))
                AS review_score_int,

            TRY_CONVERT(DATETIME2(3), NULLIF(TRIM(review_creation_date), ''))
                AS review_creation_date_dt,

            TRY_CONVERT(DATETIME2(3), NULLIF(TRIM(review_answer_timestamp), ''))
                AS review_answer_timestamp_dt

        INTO #stg_order_reviews

        FROM bronze.order_reviews;


        ------------------------------------------------------------
        -- 2. Identify duplicate composite keys
        ------------------------------------------------------------

        SELECT
            *,
            COUNT(*) OVER (
                PARTITION BY review_id, order_id
            ) AS duplicate_count

        INTO #validated_order_reviews

        FROM #stg_order_reviews;


        ------------------------------------------------------------
        -- 3. Validate records and generate rejection reasons
        ------------------------------------------------------------

        SELECT
            *,

            CONCAT_WS('; ',

                -- Review ID validation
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

                -- Order ID validation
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

                    WHEN LEN(order_id) = 32
                         AND PATINDEX(
                            '%[^0-9a-f]%',
                            order_id COLLATE Latin1_General_100_BIN2
                         ) = 0
                         AND NOT EXISTS (
                            SELECT 1
                            FROM silver.orders o
                            WHERE o.order_id = v.order_id
                         )
                        THEN 'Order ID does not exist in silver.orders'
                END,

                -- Review score validation
                CASE
                    WHEN review_score_int IS NULL
                        THEN 'Missing or invalid review_score'

                    WHEN review_score_int NOT BETWEEN 1 AND 5
                        THEN 'Review score must be between 1 and 5'
                END,

                -- Review creation timestamp validation
                CASE
                    WHEN review_creation_date_dt IS NULL
                        THEN 'Missing or invalid review_creation_date'
                END,

                -- Review answer timestamp validation
                CASE
                    WHEN review_answer_timestamp_dt IS NULL
                        THEN 'Missing or invalid review_answer_timestamp'
                END,

                -- Timestamp sequence validation
                CASE
                    WHEN review_creation_date_dt IS NOT NULL
                         AND review_answer_timestamp_dt IS NOT NULL
                         AND review_answer_timestamp_dt < review_creation_date_dt
                        THEN 'Answer timestamp is before creation date'
                END,

                -- Composite primary key validation
                CASE
                    WHEN duplicate_count > 1
                        THEN 'Duplicate review_id and order_id combination'
                END

            ) AS rejection_reason

        INTO #final_order_reviews

        FROM #validated_order_reviews v;


        ------------------------------------------------------------
        -- 4. Insert rejected records
        ------------------------------------------------------------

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


        ------------------------------------------------------------
        -- 5. Insert valid records into Silver
        ------------------------------------------------------------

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


        ------------------------------------------------------------
        -- 6. Capture load statistics
        ------------------------------------------------------------

        SELECT @total_records = COUNT(*)
        FROM #stg_order_reviews;

        SELECT @rejected_records = COUNT(*)
        FROM #final_order_reviews
        WHERE rejection_reason <> '';

        SELECT @valid_records = COUNT(*)
        FROM #final_order_reviews
        WHERE rejection_reason = '';


        ------------------------------------------------------------
        -- 7. Drop temporary tables
        ------------------------------------------------------------

        DROP TABLE #final_order_reviews;
        DROP TABLE #validated_order_reviews;
        DROP TABLE #stg_order_reviews;


        COMMIT TRANSACTION;


        ------------------------------------------------------------
        -- 8. Capture execution time
        ------------------------------------------------------------

        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        ------------------------------------------------------------
        -- 9. Print execution statistics
        ------------------------------------------------------------

        PRINT '=============================================';
        PRINT 'SILVER LOAD: ORDER REVIEWS';
        PRINT '=============================================';
        PRINT 'Total records processed: '
            + CAST(@total_records AS VARCHAR(20));

        PRINT 'Valid records inserted: '
            + CAST(@valid_records AS VARCHAR(20));

        PRINT 'Rejected records: '
            + CAST(@rejected_records AS VARCHAR(20));

        PRINT '---------------------------------------------';

        PRINT 'Duration (seconds): '
            + CAST(@duration_seconds AS VARCHAR(20));

        PRINT 'Duration (milliseconds): '
            + CAST(@duration_ms AS VARCHAR(20));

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
        PRINT 'ERROR OCCURRED DURING ORDER REVIEWS LOAD';
        PRINT 'Error message: ' + ERROR_MESSAGE();
        PRINT 'Error number: ' + CAST(ERROR_NUMBER() AS VARCHAR(20));
        PRINT 'Duration (seconds): ' + CAST(@duration_seconds AS VARCHAR(20));
        PRINT 'Duration (milliseconds): ' + CAST(@duration_ms AS VARCHAR(20));
        PRINT '=============================================';

        THROW;

    END CATCH;

END;
GO
