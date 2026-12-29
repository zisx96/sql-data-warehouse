/*
================================================================================
PROCEDURE NAME : bronze.load_bronze
PROJECT        : Olist E-commerce Data Warehouse
LAYER          : Bronze (Raw Data Ingestion)
DATABASE       : DataWarehouse

Script Purpose:
    This stored procedure performs a full load of the Bronze layer in the
    Olist E-commerce Data Warehouse by importing raw data from CSV files
    into the corresponding Bronze tables.

Parameters:
    None.
    The procedure does not accept any input parameters.

Usage:
    EXEC bronze.load_bronze;

    Execute this procedure to truncate existing Bronze table records
    and reload the complete dataset from the source CSV files.

PROCESS:
    1. Capture the pipeline start timestamp.
    2. Begin a database transaction.
    3. Truncate existing records from all Bronze tables.
    4. Load fresh data from the Olist CSV files using BULK INSERT.
    5. Commit the transaction if all loading operations succeed.
    6. Display row counts for all Bronze tables.
    7. Calculate and display the total execution time.

ERROR HANDLING:
    - SET XACT_ABORT ON helps ensure runtime errors terminate the transaction.
    - TRY/CATCH handles errors during the loading process.
    - ROLLBACK TRANSACTION reverses the changes if loading fails and a
      transaction remains active.
    - THROW re-raises the original error to the caller.

LOADING STRATEGY:
    Full Load (Truncate and Reload).

    Every execution replaces the existing Bronze data with the contents
    of the source CSV files. This procedure does not perform incremental
    loading or row-level updates.

================================================================================
*/

USE DataWarehouse;
GO

CREATE OR ALTER PROCEDURE bronze.load_bronze
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @start_time DATETIME2 = SYSDATETIME();

    BEGIN TRY

        PRINT '======================================';
        PRINT 'BRONZE LAYER LOAD STARTED';
        PRINT 'Start Time: ' + CONVERT(VARCHAR(30), @start_time, 121);
        PRINT '======================================';

        BEGIN TRANSACTION;

        -- ======================================
        -- STEP 1: TRUNCATE BRONZE TABLES
        -- ======================================

        PRINT 'Truncating Bronze tables...';

        TRUNCATE TABLE bronze.customers;
        TRUNCATE TABLE bronze.orders;
        TRUNCATE TABLE bronze.order_items;
        TRUNCATE TABLE bronze.order_payments;
        TRUNCATE TABLE bronze.order_reviews;
        TRUNCATE TABLE bronze.products;
        TRUNCATE TABLE bronze.sellers;
        TRUNCATE TABLE bronze.geolocation;
        TRUNCATE TABLE bronze.category_translation;

        -- ======================================
        -- STEP 2: LOAD CUSTOMERS
        -- ======================================

        PRINT 'Loading customers...';

        BULK INSERT bronze.customers
        FROM 'C:\Your_Project_Path\olist_datasets\olist_customers_dataset.csv'
        WITH (
            FORMAT = 'CSV',
            FIRSTROW = 2,
            FIELDQUOTE = '"',
            CODEPAGE = '65001',
            ROWTERMINATOR = '0x0a',
            TABLOCK
        );

        -- ======================================
        -- STEP 3: LOAD ORDERS
        -- ======================================

        PRINT 'Loading orders...';

        BULK INSERT bronze.orders
        FROM 'C:\Your_Project_Path\olist_datasets\olist_orders_dataset.csv'
        WITH (
            FORMAT = 'CSV',
            FIRSTROW = 2,
            FIELDQUOTE = '"',
            CODEPAGE = '65001',
            ROWTERMINATOR = '0x0a',
            TABLOCK
        );

        -- ======================================
        -- STEP 4: LOAD ORDER ITEMS
        -- ======================================

        PRINT 'Loading order items...';

        BULK INSERT bronze.order_items
        FROM 'C:\Your_Project_Path\olist_datasets\olist_order_items_dataset.csv'
        WITH (
            FORMAT = 'CSV',
            FIRSTROW = 2,
            FIELDQUOTE = '"',
            CODEPAGE = '65001',
            ROWTERMINATOR = '0x0a',
            TABLOCK
        );

        -- ======================================
        -- STEP 5: LOAD ORDER PAYMENTS
        -- ======================================

        PRINT 'Loading order payments...';

        BULK INSERT bronze.order_payments
        FROM 'C:\Your_Project_Path\olist_datasets\olist_order_payments_dataset.csv'
        WITH (
            FORMAT = 'CSV',
            FIRSTROW = 2,
            FIELDQUOTE = '"',
            CODEPAGE = '65001',
            ROWTERMINATOR = '0x0a',
            TABLOCK
        );

        -- ======================================
        -- STEP 6: LOAD ORDER REVIEWS
        -- ======================================

        PRINT 'Loading order reviews...';

        BULK INSERT bronze.order_reviews
        FROM 'C:\Your_Project_Path\olist_datasets\olist_order_reviews_dataset.csv'
        WITH (
            FORMAT = 'CSV',
            FIRSTROW = 2,
            FIELDQUOTE = '"',
            CODEPAGE = '65001',
            TABLOCK
        );

        -- ======================================
        -- STEP 7: LOAD PRODUCTS
        -- ======================================

        PRINT 'Loading products...';

        BULK INSERT bronze.products
        FROM 'C:\Your_Project_Path\olist_datasets\olist_products_dataset.csv'
        WITH (
            FORMAT = 'CSV',
            FIRSTROW = 2,
            FIELDQUOTE = '"',
            CODEPAGE = '65001',
            ROWTERMINATOR = '0x0a',
            TABLOCK
        );

        -- ======================================
        -- STEP 8: LOAD SELLERS
        -- ======================================

        PRINT 'Loading sellers...';

        BULK INSERT bronze.sellers
        FROM 'C:\Your_Project_Path\olist_datasets\olist_sellers_dataset.csv'
        WITH (
            FORMAT = 'CSV',
            FIRSTROW = 2,
            FIELDQUOTE = '"',
            CODEPAGE = '65001',
            ROWTERMINATOR = '0x0a',
            TABLOCK
        );

        -- ======================================
        -- STEP 9: LOAD GEOLOCATION
        -- ======================================

        PRINT 'Loading geolocation...';

        BULK INSERT bronze.geolocation
        FROM 'C:\Your_Project_Path\olist_datasets\olist_geolocation_dataset.csv'
        WITH (
            FORMAT = 'CSV',
            FIRSTROW = 2,
            FIELDQUOTE = '"',
            CODEPAGE = '65001',
            ROWTERMINATOR = '0x0a',
            TABLOCK
        );

        -- ======================================
        -- STEP 10: LOAD CATEGORY TRANSLATION
        -- ======================================

        PRINT 'Loading category translation...';

        BULK INSERT bronze.category_translation
        FROM 'C:\Your_Project_Path\olist_datasets\product_category_name_translation.csv'
        WITH (
            FORMAT = 'CSV',
            FIRSTROW = 2,
            FIELDQUOTE = '"',
            CODEPAGE = '65001',
            ROWTERMINATOR = '0x0a',
            TABLOCK
        );

        COMMIT TRANSACTION;

        -- ======================================
        -- STEP 11: VERIFY ROW COUNTS
        -- ======================================

        PRINT '======================================';
        PRINT 'BRONZE LOAD COMPLETED SUCCESSFULLY';
        PRINT '======================================';

        SELECT 'customers' AS table_name, COUNT(*) AS total_rows FROM bronze.customers
        UNION ALL
        SELECT 'orders', COUNT(*) FROM bronze.orders
        UNION ALL
        SELECT 'order_items', COUNT(*) FROM bronze.order_items
        UNION ALL
        SELECT 'order_payments', COUNT(*) FROM bronze.order_payments
        UNION ALL
        SELECT 'order_reviews', COUNT(*) FROM bronze.order_reviews
        UNION ALL
        SELECT 'products', COUNT(*) FROM bronze.products
        UNION ALL
        SELECT 'sellers', COUNT(*) FROM bronze.sellers
        UNION ALL
        SELECT 'geolocation', COUNT(*) FROM bronze.geolocation
        UNION ALL
        SELECT 'category_translation', COUNT(*) FROM bronze.category_translation;

        PRINT 'Total Execution Time: ' +
            CAST(DATEDIFF(SECOND, @start_time, SYSDATETIME()) AS VARCHAR(20)) +
            ' seconds';

    END TRY

    BEGIN CATCH

        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        PRINT '======================================';
        PRINT 'BRONZE LOAD FAILED';
        PRINT 'Error Number: ' + CAST(ERROR_NUMBER() AS VARCHAR(20));
        PRINT 'Error Line: ' + CAST(ERROR_LINE() AS VARCHAR(20));
        PRINT 'Error Message: ' + ERROR_MESSAGE();
        PRINT '======================================';

        THROW;

    END CATCH
END;
GO
