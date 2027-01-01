
/*
=========================================================
DDL Script: Create Silver Tables
=========================================================

Database : DataWarehouse
Schema   : silver
Purpose  : Create cleansed and standardized tables
           for Olist E-Commerce datasets.

Design:
    - Appropriate SQL Server data types.
    - Preserve original source identifiers.
    - Support data lineage and batch tracking.
    - No business-level transformations in DDL.
    - Surrogate keys will be introduced in Gold.
=========================================================
*/

USE DataWarehouse;
GO

SET NOCOUNT ON;
GO

-- =============================================
-- CREATE SILVER SCHEMA
-- =============================================

IF NOT EXISTS (
    SELECT 1
    FROM sys.schemas
    WHERE name = 'silver'
)
BEGIN
    EXEC('CREATE SCHEMA silver');
END;
GO

-- =============================================
-- 1. CUSTOMERS
-- =============================================

IF OBJECT_ID('silver.customers', 'U') IS NULL
BEGIN
    CREATE TABLE silver.customers (
        customer_id CHAR(32) NOT NULL,
        customer_unique_id CHAR(32) NOT NULL,
        customer_zip_code_prefix CHAR(5),
        customer_city NVARCHAR(100),
        customer_state CHAR(2),

        dwh_create_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME(),

        CONSTRAINT PK_silver_customers
            PRIMARY KEY (customer_id)
    );
END;
GO

-- =============================================
-- 1.1 REJECTED CUSTOMERS
-- =============================================

IF OBJECT_ID('silver.customers_rejected', 'U') IS NULL
BEGIN
    CREATE TABLE silver.customers_rejected (
        customer_id VARCHAR(100),
        customer_unique_id VARCHAR(100),
        customer_zip_code_prefix VARCHAR(100),
        customer_city NVARCHAR(4000),
        customer_state VARCHAR(100),

        rejection_reason VARCHAR(500),

        rejection_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME()
    );
END;
GO

-- =============================================
-- 2. ORDERS
-- =============================================

IF OBJECT_ID('silver.orders', 'U') IS NULL
BEGIN
    CREATE TABLE silver.orders (
        order_id CHAR(32) NOT NULL,
        customer_id CHAR(32) NOT NULL,
        order_status VARCHAR(30) NOT NULL,
        order_purchase_timestamp DATETIME2(3) NOT NULL,
        order_approved_at DATETIME2(3),
        order_delivered_carrier_date DATETIME2(3),
        order_delivered_customer_date DATETIME2(3),
        order_estimated_delivery_date DATETIME2(3),

         -- Data quality flag
        is_date_sequence_valid BIT NOT NULL,

        -- Warehouse audit column
        dwh_create_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME(),
       
        CONSTRAINT PK_silver_orders
            PRIMARY KEY (order_id),

        CONSTRAINT CK_silver_orders_status
            CHECK (
                order_status IN (
                    'approved',
                    'canceled',
                    'created',
                    'delivered',
                    'invoiced',
                    'processing',
                    'shipped',
                    'unavailable'
                )
            )
    );
END;
GO

-- =============================================
-- 2.1 REJECTED ORDERS
-- =============================================

IF OBJECT_ID('silver.orders_rejected', 'U') IS NULL
BEGIN
    CREATE TABLE silver.orders_rejected
    (
        order_id VARCHAR(100),
        customer_id VARCHAR(100),
        order_status VARCHAR(100),

        order_purchase_timestamp VARCHAR(100),
        order_approved_at VARCHAR(100),
        order_delivered_carrier_date VARCHAR(100),
        order_delivered_customer_date VARCHAR(100),
        order_estimated_delivery_date VARCHAR(100),

        rejection_reason VARCHAR(500),

        rejection_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME()
    );
END;
GO

-- =============================================
-- 3. ORDER ITEMS
-- =============================================

IF OBJECT_ID('silver.order_items', 'U') IS NULL
BEGIN
    CREATE TABLE silver.order_items
    (
        order_id CHAR(32) NOT NULL,
        order_item_id INT NOT NULL,
        product_id CHAR(32) NOT NULL,
        seller_id CHAR(32) NOT NULL,
        shipping_limit_date DATETIME2(3) NOT NULL,
        price DECIMAL(10,2) NOT NULL,
        freight_value DECIMAL(10,2) NOT NULL,

        -- Warehouse audit column
        dwh_create_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME(),

        CONSTRAINT PK_silver_order_items
            PRIMARY KEY (order_id, order_item_id),

        CONSTRAINT CK_silver_order_items_item_id
            CHECK (order_item_id > 0),

        CONSTRAINT CK_silver_order_items_price
            CHECK (price >= 0),

        CONSTRAINT CK_silver_order_items_freight
            CHECK (freight_value >= 0)
    );
END;
GO

-- =============================================
-- 3.1 REJECTED ORDERS ITEMS
-- =============================================

IF OBJECT_ID('silver.order_items_rejected', 'U') IS NULL
BEGIN
    CREATE TABLE silver.order_items_rejected
    (
        order_id VARCHAR(100),
        order_item_id VARCHAR(100),
        product_id VARCHAR(100),
        seller_id VARCHAR(100),
        shipping_limit_date VARCHAR(100),
        price VARCHAR(100),
        freight_value VARCHAR(100),

        rejection_reason VARCHAR(1000) NOT NULL,

        rejected_at DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME()
    );
END;
GO

-- =============================================
-- 4. ORDER PAYMENTS
-- =============================================

IF OBJECT_ID('silver.order_payments', 'U') IS NULL
BEGIN
    CREATE TABLE silver.order_payments
    (
        order_id CHAR(32) NOT NULL,
        payment_sequential INT NOT NULL,
        payment_type VARCHAR(50) NOT NULL,
        payment_installments INT NOT NULL,
        payment_value DECIMAL(10,2) NOT NULL,

        -- Data quality flag
        is_payment_sequence_valid BIT NOT NULL,

        -- Warehouse audit column
        dwh_create_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME(),

        CONSTRAINT PK_silver_order_payments
            PRIMARY KEY (order_id, payment_sequential),

        CONSTRAINT CK_silver_order_payments_sequence
            CHECK (payment_sequential > 0),

        CONSTRAINT CK_silver_order_payments_installments
            CHECK (payment_installments >= 0),

        CONSTRAINT CK_silver_order_payments_value
            CHECK (payment_value >= 0)
    );
END;
GO

-- =============================================
-- 4.1 REJECTED ORDERS PAYMENTS
-- =============================================

IF OBJECT_ID('silver.order_payments_rejects', 'U') IS NULL
BEGIN
    CREATE TABLE silver.order_payments_rejects
    (
        order_id VARCHAR(50) NULL,
        payment_sequential VARCHAR(50) NULL,
        payment_type VARCHAR(50) NULL,
        payment_installments VARCHAR(50) NULL,
        payment_value VARCHAR(50) NULL,

        rejection_reason VARCHAR(500) NOT NULL,

        -- Warehouse audit column
        dwh_reject_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME()
    );
END;
GO

-- =============================================
-- 5. ORDER REVIEWS
-- =============================================

IF OBJECT_ID('silver.order_reviews', 'U') IS NULL
BEGIN
    CREATE TABLE silver.order_reviews
    (
        review_id CHAR(32) NOT NULL,
        order_id CHAR(32) NOT NULL,
        review_score INT NOT NULL,

        review_comment_title VARCHAR(100) NULL,
        review_comment_message VARCHAR(500) NULL,

        review_creation_date DATETIME2(3) NOT NULL,
        review_answer_timestamp DATETIME2(3) NOT NULL,

        dwh_create_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME(),

        CONSTRAINT PK_silver_order_reviews
            PRIMARY KEY (review_id, order_id),

        CONSTRAINT CK_silver_order_reviews_score
            CHECK (review_score BETWEEN 1 AND 5)
    );
END;
GO

-- =============================================
-- 5.1 REJECTED ORDER REVIEWS
-- =============================================

IF OBJECT_ID('silver.order_reviews_rejects', 'U') IS NULL
BEGIN
    CREATE TABLE silver.order_reviews_rejects
    (
        review_id VARCHAR(50) NULL,
        order_id VARCHAR(50) NULL,
        review_score VARCHAR(50) NULL,

        review_comment_title VARCHAR(500) NULL,
        review_comment_message VARCHAR(1000) NULL,

        review_creation_date VARCHAR(50) NULL,
        review_answer_timestamp VARCHAR(50) NULL,

        rejection_reason VARCHAR(500) NOT NULL,

        dwh_reject_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME()
    );
END;
GO

-- =============================================
-- 6. PRODUCTS
-- =============================================

IF OBJECT_ID('silver.products', 'U') IS NULL
BEGIN
    CREATE TABLE silver.products
    (
        product_id CHAR(32) NOT NULL,
        product_category_name VARCHAR(100) NULL,

        product_name_lenght INT NULL,
        product_description_lenght INT NULL,
        product_photos_qty INT NULL,

        product_weight_g INT NULL,
        product_length_cm INT NULL,
        product_height_cm INT NULL,
        product_width_cm INT NULL,

        dwh_create_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME(),

        CONSTRAINT PK_silver_products
            PRIMARY KEY (product_id),

        CONSTRAINT CK_silver_products_name_length
            CHECK (product_name_lenght IS NULL OR product_name_lenght > 0),

        CONSTRAINT CK_silver_products_description_length
            CHECK (product_description_lenght IS NULL OR product_description_lenght > 0),

        CONSTRAINT CK_silver_products_photos_qty
            CHECK (product_photos_qty IS NULL OR product_photos_qty > 0),

        CONSTRAINT CK_silver_products_weight
            CHECK (product_weight_g IS NULL OR product_weight_g >= 0),

        CONSTRAINT CK_silver_products_length
            CHECK (product_length_cm IS NULL OR product_length_cm > 0),

        CONSTRAINT CK_silver_products_height
            CHECK (product_height_cm IS NULL OR product_height_cm > 0),

        CONSTRAINT CK_silver_products_width
            CHECK (product_width_cm IS NULL OR product_width_cm > 0)
    );
END;
GO

-- =============================================
-- 6.1 REJECTED PRODUCTS
-- =============================================

IF OBJECT_ID('silver.products_rejects', 'U') IS NULL
BEGIN
    CREATE TABLE silver.products_rejects
    (
        product_id VARCHAR(50) NULL,
        product_category_name VARCHAR(500) NULL,

        product_name_lenght VARCHAR(50) NULL,
        product_description_lenght VARCHAR(50) NULL,
        product_photos_qty VARCHAR(50) NULL,

        product_weight_g VARCHAR(50) NULL,
        product_length_cm VARCHAR(50) NULL,
        product_height_cm VARCHAR(50) NULL,
        product_width_cm VARCHAR(50) NULL,

        rejection_reason VARCHAR(500) NOT NULL,

        dwh_reject_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME()
    );
END;
GO

-- =============================================
-- 7. SELLERS
-- =============================================

IF OBJECT_ID('silver.sellers', 'U') IS NULL
BEGIN
    CREATE TABLE silver.sellers
    (
        seller_id CHAR(32) NOT NULL,

        seller_zip_code_prefix CHAR(5) NOT NULL,

        seller_city VARCHAR(100) NULL,

        seller_state CHAR(2) NOT NULL,

        dwh_create_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME(),

        CONSTRAINT PK_silver_sellers
            PRIMARY KEY (seller_id),

        CONSTRAINT CK_silver_sellers_zip_code
            CHECK (
                seller_zip_code_prefix NOT LIKE '%[^0-9]%'
            ),

        CONSTRAINT CK_silver_sellers_state
            CHECK (
                seller_state NOT LIKE '%[^A-Z]%'
            )
    );
END;
GO

-- =============================================
-- 7.1 REJECTED SELLERS
-- =============================================

IF OBJECT_ID('silver.sellers_rejects', 'U') IS NULL
BEGIN
    CREATE TABLE silver.sellers_rejects
    (
        seller_id VARCHAR(50) NULL,

        seller_zip_code_prefix VARCHAR(50) NULL,

        seller_city VARCHAR(500) NULL,

        seller_state VARCHAR(50) NULL,

        rejection_reason VARCHAR(500) NOT NULL,

        dwh_reject_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME()
    );
END;
GO

-- =============================================
-- 8. GEOLOCATION
-- =============================================

IF OBJECT_ID('silver.geolocation', 'U') IS NOT NULL
    DROP TABLE silver.geolocation;
GO

CREATE TABLE silver.geolocation
(
    geolocation_id  BIGINT IDENTITY(1,1) NOT NULL,
    zip_code_prefix CHAR(5) NOT NULL,
    latitude        DECIMAL(18,15) NOT NULL,
    longitude       DECIMAL(18,15) NOT NULL,
    city            NVARCHAR(100) NOT NULL,
    state           CHAR(2) NOT NULL,

    CONSTRAINT PK_silver_geolocation
        PRIMARY KEY (geolocation_id),

    CONSTRAINT UQ_silver_geolocation
        UNIQUE
        (
            zip_code_prefix,
            latitude,
            longitude,
            city,
            state
        )
);
GO

-- =============================================
-- 8.1 REJECTED GEOLOCATION
-- =============================================

IF OBJECT_ID('silver.geolocation_rejects', 'U') IS NOT NULL
    DROP TABLE silver.geolocation_rejects;
GO

CREATE TABLE silver.geolocation_rejects
(
    reject_id        BIGINT IDENTITY(1,1) NOT NULL,
    zip_code_prefix  VARCHAR(50) NULL,
    latitude         VARCHAR(50) NULL,
    longitude        VARCHAR(50) NULL,
    city             VARCHAR(255) NULL,
    state            VARCHAR(50) NULL,
    rejection_reason VARCHAR(1000) NOT NULL,
    rejection_date   DATETIME2 DEFAULT GETDATE(),

    CONSTRAINT PK_silver_geolocation_rejects
        PRIMARY KEY (reject_id)
);
GO

-- =============================================
-- 9. CATEGORY TRANSLATION
-- =============================================

IF OBJECT_ID('silver.category_translation', 'U') IS NULL
BEGIN
    CREATE TABLE silver.category_translation (
        product_category_name NVARCHAR(100),
        product_category_name_english NVARCHAR(100),

        dwh_create_date DATETIME2(3)
            NOT NULL DEFAULT SYSUTCDATETIME()
    );
END;
GO

-- =============================================
-- VERIFY SILVER TABLES
-- =============================================

SELECT
    TABLE_SCHEMA,
    TABLE_NAME
FROM INFORMATION_SCHEMA.TABLES
WHERE TABLE_SCHEMA = 'silver'
ORDER BY TABLE_NAME;
GO
