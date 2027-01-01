
/*
===============================================================================
Stored Procedure: silver.load_geolocation
===============================================================================

Purpose:
    Load cleansed and validated geolocation records from Bronze into Silver.

Source:
    bronze.geolocation

Targets:
    silver.geolocation
    silver.geolocation_rejects

Processing:
    1. Capture procedure execution start time.
    2. Extract raw geolocation records from Bronze.
    3. Normalize empty strings, whitespace and casing.
    4. Convert latitude and longitude using TRY_CONVERT.
    5. Validate ZIP prefix, coordinates, city and state.
    6. Identify exact duplicate valid records.
    7. Insert invalid and duplicate records into the reject table.
    8. Insert valid and deduplicated records into Silver.
    9. Calculate record counts and execution duration.
   10. Display execution summary.

Load Strategy:
    Full Refresh

===============================================================================
*/

CREATE OR ALTER PROCEDURE silver.load_geolocation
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

        BEGIN TRANSACTION;


        /*
        -----------------------------------------------------------------------
        STEP 1: EXTRACT DATA FROM BRONZE
        -----------------------------------------------------------------------
        Extract raw geolocation records into a temporary staging table.
        Preserve the original source values for validation and rejection.
        */

        DROP TABLE IF EXISTS #staged_geolocation;

        SELECT
            IDENTITY(BIGINT, 1, 1) AS source_row_id,
            geolocation_zip_code_prefix,
            geolocation_lat,
            geolocation_lng,
            geolocation_city,
            geolocation_state

        INTO #staged_geolocation
        FROM bronze.geolocation;


        -- Calculate total source records

        SELECT
            @total_records = COUNT_BIG(*)
        FROM #staged_geolocation;


        /*
        -----------------------------------------------------------------------
        STEP 2: CLEAN AND STANDARDIZE DATA
        -----------------------------------------------------------------------
        Preserve original source values and apply standardization.

        Transformations:
            - TRIM(): Remove leading and trailing spaces.
            - NULLIF(): Convert empty strings into NULL.
            - TRY_CONVERT(): Safely convert coordinates.
            - UPPER(): Standardize city and state casing.
        */

        DROP TABLE IF EXISTS #cleaned_geolocation;

        SELECT
            source_row_id,

            -- Preserve original source values
            geolocation_zip_code_prefix AS raw_zip_code_prefix,
            geolocation_lat AS raw_latitude,
            geolocation_lng AS raw_longitude,
            geolocation_city AS raw_city,
            geolocation_state AS raw_state,

            -- Normalize ZIP code prefix
            NULLIF(
                TRIM(geolocation_zip_code_prefix),
                ''
            ) AS zip_code_prefix,

            -- Convert latitude
            TRY_CONVERT(
                DECIMAL(18,15),
                NULLIF(TRIM(geolocation_lat), '')
            ) AS latitude,

            -- Convert longitude
            TRY_CONVERT(
                DECIMAL(18,15),
                NULLIF(TRIM(geolocation_lng), '')
            ) AS longitude,

            -- Standardize city
            UPPER(
                NULLIF(TRIM(geolocation_city), '')
            ) AS city,

            -- Standardize state
            UPPER(
                NULLIF(TRIM(geolocation_state), '')
            ) AS state

        INTO #cleaned_geolocation
        FROM #staged_geolocation;


        /*
        -----------------------------------------------------------------------
        STEP 3: VALIDATE DATA
        -----------------------------------------------------------------------
        Identify invalid records and generate rejection reasons.

        Validation rules:
            - ZIP prefix must contain exactly 5 numeric characters.
            - Latitude must be between -90 and 90.
            - Longitude must be between -180 and 180.
            - City must be present.
            - State must contain exactly 2 uppercase alphabetic characters.

        CONCAT_WS combines all applicable rejection reasons.
        */

        DROP TABLE IF EXISTS #validated_geolocation;

        SELECT
            *,

            CONCAT_WS(
                '; ',

                -- ZIP prefix validation
                CASE
                    WHEN zip_code_prefix IS NULL
                        THEN 'Missing ZIP code prefix'

                    WHEN DATALENGTH(zip_code_prefix) <> 5
                      OR zip_code_prefix LIKE '%[^0-9]%'
                        THEN 'Invalid ZIP code prefix'
                END,

                -- Latitude validation
                CASE
                    WHEN raw_latitude IS NULL
                      OR TRIM(raw_latitude) = ''
                        THEN 'Missing latitude'

                    WHEN latitude IS NULL
                        THEN 'Invalid latitude format'

                    WHEN latitude < -90 OR latitude > 90
                        THEN 'Latitude out of valid range'
                END,

                -- Longitude validation
                CASE
                    WHEN raw_longitude IS NULL
                      OR TRIM(raw_longitude) = ''
                        THEN 'Missing longitude'

                    WHEN longitude IS NULL
                        THEN 'Invalid longitude format'

                    WHEN longitude < -180 OR longitude > 180
                        THEN 'Longitude out of valid range'
                END,

                -- City validation
                CASE
                    WHEN city IS NULL
                        THEN 'Missing city'
                END,

                -- State validation
                CASE
                    WHEN state IS NULL
                        THEN 'Missing state'

                    WHEN LEN(state) <> 2
                      OR state LIKE '%[^A-Z]%'
                        THEN 'Invalid state'
                END

            ) AS rejection_reason

        INTO #validated_geolocation
        FROM #cleaned_geolocation;


        /*
        -----------------------------------------------------------------------
        STEP 4: IDENTIFY EXACT DUPLICATE VALID RECORDS
        -----------------------------------------------------------------------
        Identify duplicate records using all cleaned geolocation attributes.

        ROW_NUMBER:
            Assigns a sequence number to each exact duplicate group.
            The first occurrence is retained.
        */

        DROP TABLE IF EXISTS #deduplicated_geolocation;

        WITH duplicate_check AS
        (
            SELECT
                *,

                ROW_NUMBER() OVER
                (
                    PARTITION BY
                        zip_code_prefix,
                        latitude,
                        longitude,
                        city,
                        state

                    ORDER BY source_row_id

                ) AS duplicate_rank

            FROM #validated_geolocation
            WHERE rejection_reason = ''
        )

        SELECT
            *,

            CASE
                WHEN duplicate_rank > 1
                    THEN 'Duplicate geolocation record'
                ELSE ''
            END AS duplicate_reason

        INTO #deduplicated_geolocation
        FROM duplicate_check;


        /*
        -----------------------------------------------------------------------
        STEP 5: INSERT REJECTED RECORDS
        -----------------------------------------------------------------------
        Insert invalid records and exact duplicates into the reject table.
        */

        TRUNCATE TABLE silver.geolocation_rejects;


        -- Insert records that failed validation

        INSERT INTO silver.geolocation_rejects
        (
            zip_code_prefix,
            latitude,
            longitude,
            city,
            state,
            rejection_reason
        )

        SELECT
            raw_zip_code_prefix,
            raw_latitude,
            raw_longitude,
            raw_city,
            raw_state,
            rejection_reason

        FROM #validated_geolocation
        WHERE rejection_reason <> '';


        -- Insert exact duplicate records

        INSERT INTO silver.geolocation_rejects
        (
            zip_code_prefix,
            latitude,
            longitude,
            city,
            state,
            rejection_reason
        )

        SELECT
            raw_zip_code_prefix,
            raw_latitude,
            raw_longitude,
            raw_city,
            raw_state,
            duplicate_reason

        FROM #deduplicated_geolocation
        WHERE duplicate_reason <> '';


        -- Calculate total rejected records

        SELECT
            @rejected_records = COUNT_BIG(*)
        FROM silver.geolocation_rejects;


        /*
        -----------------------------------------------------------------------
        STEP 6: LOAD VALID RECORDS INTO SILVER
        -----------------------------------------------------------------------
        Insert only valid records and retain the first occurrence
        of each exact duplicate group.
        */

        TRUNCATE TABLE silver.geolocation;

        INSERT INTO silver.geolocation
        (
            zip_code_prefix,
            latitude,
            longitude,
            city,
            state
        )

        SELECT
            zip_code_prefix,
            latitude,
            longitude,
            city,
            state

        FROM #deduplicated_geolocation
        WHERE duplicate_rank = 1;

        SET @valid_records = @@ROWCOUNT;


        /*
        -----------------------------------------------------------------------
        STEP 7: CLEAN UP TEMPORARY TABLES
        -----------------------------------------------------------------------
        Remove temporary staging tables after processing.
        */

        DROP TABLE IF EXISTS #deduplicated_geolocation;
        DROP TABLE IF EXISTS #validated_geolocation;
        DROP TABLE IF EXISTS #cleaned_geolocation;
        DROP TABLE IF EXISTS #staged_geolocation;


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
        PRINT 'SILVER GEOLOCATION LOAD COMPLETED SUCCESSFULLY';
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


        DROP TABLE IF EXISTS #deduplicated_geolocation;
        DROP TABLE IF EXISTS #validated_geolocation;
        DROP TABLE IF EXISTS #cleaned_geolocation;
        DROP TABLE IF EXISTS #staged_geolocation;


        SET @end_time = SYSDATETIME();

        SET @duration_seconds =
            DATEDIFF(SECOND, @start_time, @end_time);

        SET @duration_ms =
            DATEDIFF_BIG(MILLISECOND, @start_time, @end_time);


        PRINT '=============================================================';
        PRINT 'SILVER GEOLOCATION LOAD FAILED';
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
