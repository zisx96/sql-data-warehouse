
/*
=========================================================
DDL Script: Create Bronze Tables
=========================================================

Database : DataWarehouse
Schema   : bronze
Purpose  : Create raw tables for the Olist E-Commerce
           source datasets.

Source Files:
    1. olist_customers_dataset.csv
    2. olist_orders_dataset.csv
    3. olist_order_items_dataset.csv
    4. olist_order_payments_dataset.csv
    5. olist_order_reviews_dataset.csv
    6. olist_products_dataset.csv
    7. olist_sellers_dataset.csv
    8. olist_geolocation_dataset.csv
    9. product_category_name_translation.csv

NOTE:
    - Preserve source column names.
    - No data cleaning or transformations.
    - No primary or foreign key constraints.
    - Data type conversions will happen in Silver.
=========================================================
*/

USE DataWarehouse;
GO

-- =============================================
-- CREATE BRONZE SCHEMA
-- =============================================

IF NOT EXISTS (
    SELECT 1
    FROM sys.schemas
    WHERE name = 'bronze'
)
BEGIN
    EXEC('CREATE SCHEMA bronze');
END;
GO

-- =============================================
-- CREATE BRONZE TABLES
-- =============================================

-- 1. CUSTOMERS
IF OBJECT_ID('bronze.customers', 'U') IS NULL
BEGIN
    CREATE TABLE bronze.customers (
        customer_id VARCHAR(50),
        customer_unique_id VARCHAR(50),
        customer_zip_code_prefix VARCHAR(50),
        customer_city NVARCHAR(100),
        customer_state VARCHAR(50)
    );
END;
GO

-- 2. ORDERS
IF OBJECT_ID('bronze.orders', 'U') IS NULL
BEGIN
    CREATE TABLE bronze.orders (
        order_id VARCHAR(50),
        customer_id VARCHAR(50),
        order_status VARCHAR(50),
        order_purchase_timestamp VARCHAR(50),
        order_approved_at VARCHAR(50),
        order_delivered_carrier_date VARCHAR(50),
        order_delivered_customer_date VARCHAR(50),
        order_estimated_delivery_date VARCHAR(50)
    );
END;
GO

-- 3. ORDER ITEMS
IF OBJECT_ID('bronze.order_items', 'U') IS NULL
BEGIN
    CREATE TABLE bronze.order_items (
        order_id VARCHAR(50),
        order_item_id VARCHAR(50),
        product_id VARCHAR(50),
        seller_id VARCHAR(50),
        shipping_limit_date VARCHAR(50),
        price VARCHAR(50),
        freight_value VARCHAR(50)
    );
END;
GO

-- 4. ORDER PAYMENTS
IF OBJECT_ID('bronze.order_payments', 'U') IS NULL
BEGIN
    CREATE TABLE bronze.order_payments (
        order_id VARCHAR(50),
        payment_sequential VARCHAR(50),
        payment_type VARCHAR(50),
        payment_installments VARCHAR(50),
        payment_value VARCHAR(50)
    );
END;
GO

-- 5. ORDER REVIEWS
IF OBJECT_ID('bronze.order_reviews', 'U') IS NULL
BEGIN
    CREATE TABLE bronze.order_reviews (
        review_id VARCHAR(50),
        order_id VARCHAR(50),
        review_score VARCHAR(50),
        review_comment_title VARCHAR(MAX),
        review_comment_message VARCHAR(MAX),
        review_creation_date VARCHAR(50),
        review_answer_timestamp VARCHAR(50)
    );
END;
GO

-- 6. PRODUCTS
IF OBJECT_ID('bronze.products', 'U') IS NULL
BEGIN
    CREATE TABLE bronze.products (
        product_id VARCHAR(50),
        product_category_name NVARCHAR(100),
        product_name_lenght VARCHAR(50),
        product_description_lenght VARCHAR(50),
        product_photos_qty VARCHAR(50),
        product_weight_g VARCHAR(50),
        product_length_cm VARCHAR(50),
        product_height_cm VARCHAR(50),
        product_width_cm VARCHAR(50)
    );
END;
GO

-- 7. SELLERS
IF OBJECT_ID('bronze.sellers', 'U') IS NULL
BEGIN
    CREATE TABLE bronze.sellers (
        seller_id VARCHAR(50),
        seller_zip_code_prefix VARCHAR(50),
        seller_city NVARCHAR(100),
        seller_state VARCHAR(50)
    );
END;
GO

-- 8. GEOLOCATION
IF OBJECT_ID('bronze.geolocation', 'U') IS NULL
BEGIN
    CREATE TABLE bronze.geolocation (
        geolocation_zip_code_prefix VARCHAR(50),
        geolocation_lat VARCHAR(50),
        geolocation_lng VARCHAR(50),
        geolocation_city NVARCHAR(100),
        geolocation_state VARCHAR(50)
    );
END;
GO

-- 9. CATEGORY TRANSLATION
IF OBJECT_ID('bronze.category_translation', 'U') IS NULL
BEGIN
    CREATE TABLE bronze.category_translation (
        product_category_name NVARCHAR(100),
        product_category_name_english NVARCHAR(100)
    );
END;
GO

-- =============================================
-- VERIFY BRONZE TABLES
-- =============================================

SELECT
    TABLE_SCHEMA,
    TABLE_NAME
FROM INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = 'bronze'
ORDER BY TABLE_NAME;
