
/*
===============================================================================
Stored Procedure: silver.load_category_translation
===============================================================================

Purpose:
    Load cleansed and validated category translations from Bronze into Silver.

Source:
    bronze.category_translation

Target:
    silver.category_translation

Processing:
    1. Capture procedure execution start time.
    2. Extract raw category translation records from Bronze.
    3. Normalize empty strings and whitespace.
    4. Validate Portuguese and English category names.
    5. Remove exact duplicate records.
    6. Validate Portuguese category mappings.
    7. Perform a transactional full refresh of the Silver table.
    8. Calculate record counts and execution duration.
    9. Display execution summary.

Validation Rules:
    - Portuguese category name must not be NULL or blank.
    - English category name must not be NULL or blank.
    - Each Portuguese category must map to only one English category.

Business Rules:
    - Exact duplicate records are removed.
    - Multiple Portuguese categories may map to the same English category.
    - Original category casing and accents are preserved.
    - Bronze records are never modified.

Error Handling:
    - XACT_ABORT ensures transaction safety.
    - TRY...CATCH handles errors.
    - THROW returns the original error to the caller.

Load Strategy:
    Full Refresh: silver.category_translation

===============================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_category_translation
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
        STEP 1: EXTRACT DATA FROM BRONZE
        -----------------------------------------------------------------------
        Extract raw category translation records without modifying
        the source data.
        */

        DROP TABLE IF EXISTS #staged_category_translation;

        SELECT
            product_category_name,
            product_category_name_english

        INTO #staged_category_translation
        FROM bronze.category_translation;


        -- Calculate total source records

        SELECT
            @total_records = COUNT_BIG(*)
        FROM #staged_category_translation;


        /*
        -----------------------------------------------------------------------
        STEP 2: CLEAN AND STANDARDIZE DATA
        -----------------------------------------------------------------------
        Trim whitespace and convert empty strings into NULL values.
        Preserve original casing and accents.
        */

        DROP TABLE IF EXISTS #cleaned_category_translation;

        SELECT
            NULLIF(TRIM(product_category_name), '')
                AS product_category_name,

            NULLIF(TRIM(product_category_name_english), '')
                AS product_category_name_english

        INTO #cleaned_category_translation
        FROM #staged_category_translation;


        /*
        -----------------------------------------------------------------------
        STEP 3: VALIDATE REQUIRED CATEGORY NAMES
        -----------------------------------------------------------------------
        Both Portuguese and English category names are required.

        Abort the load if any record contains a missing or blank value.
        */

        IF EXISTS
        (
            SELECT 1
            FROM #cleaned_category_translation
            WHERE
                product_category_name IS NULL
                OR product_category_name_english IS NULL
        )
        BEGIN
            THROW 50001,
                'Category translation load failed: Missing or blank category name.',
                1;
        END;


        /*
        -----------------------------------------------------------------------
        STEP 4: REMOVE EXACT DUPLICATE RECORDS
        -----------------------------------------------------------------------
        Retain only distinct Portuguese-English category mappings.
        */

        DROP TABLE IF EXISTS #deduplicated_category_translation;

        SELECT DISTINCT
            product_category_name,
            product_category_name_english

        INTO #deduplicated_category_translation
        FROM #cleaned_category_translation;


        /*
        -----------------------------------------------------------------------
        STEP 5: VALIDATE PORTUGUESE CATEGORY MAPPINGS
        -----------------------------------------------------------------------
        Each Portuguese category must map to exactly one English category.

        Multiple Portuguese categories may share the same English translation.
        */

        IF EXISTS
        (
            SELECT
                product_category_name

            FROM #deduplicated_category_translation

            GROUP BY
                product_category_name

            HAVING COUNT(*) > 1
        )
        BEGIN
            THROW 50002,
                'Category translation load failed: A Portuguese category has multiple English translations.',
                1;
        END;


        /*
        -----------------------------------------------------------------------
        STEP 6: TRANSACTIONAL FULL REFRESH
        -----------------------------------------------------------------------
        Start the transaction only after all extraction and validation
        steps have completed successfully.
        */

        BEGIN TRANSACTION;

        TRUNCATE TABLE silver.category_translation;

        INSERT INTO silver.category_translation
        (
            product_category_name,
            product_category_name_english
        )

        SELECT
            product_category_name,
            product_category_name_english

        FROM #deduplicated_category_translation;

        SET @valid_records = @@ROWCOUNT;


        /*
        -----------------------------------------------------------------------
        STEP 7: CALCULATE RECORD COUNTS
        -----------------------------------------------------------------------
        Calculate the number of records removed through exact deduplication.
        */

        SET @rejected_records =
            @total_records - @valid_records;


        /*
        -----------------------------------------------------------------------
        STEP 8: CLEAN UP TEMPORARY TABLES
        -----------------------------------------------------------------------
        Remove staging and validation tables.
        */

        DROP TABLE IF EXISTS #deduplicated_category_translation;
        DROP TABLE IF EXISTS #cleaned_category_translation;
        DROP TABLE IF EXISTS #staged_category_translation;


        /*
        -----------------------------------------------------------------------
        STEP 9: COMMIT TRANSACTION
        -----------------------------------------------------------------------
        Commit the full refresh after successful insertion.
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
        PRINT 'SILVER CATEGORY TRANSLATION LOAD COMPLETED SUCCESSFULLY';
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


        DROP TABLE IF EXISTS #deduplicated_category_translation;
        DROP TABLE IF EXISTS #cleaned_category_translation;
        DROP TABLE IF EXISTS #staged_category_translation;


        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        PRINT '=============================================================';
        PRINT 'SILVER CATEGORY TRANSLATION LOAD FAILED';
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
