/*
===============================================================================
SILVER LAYER: DATA QUALITY CHECKS
===============================================================================

Purpose:
    Validate the quality and consistency of all Silver layer tables.

Tables:
    1. silver.customers
    2. silver.orders
    3. silver.order_items
    4. silver.order_payments
    5. silver.order_reviews
    6. silver.products
    7. silver.sellers
    8. silver.geolocation
    9. silver.category_translation

Checks:
    - Record counts
    - NULL values in required columns
    - Primary key uniqueness
    - Referential integrity
    - Valid domain values
    - Numeric ranges
    - Business rule consistency

Note:
    These queries are diagnostic only.
    They do not modify Silver data.
===============================================================================
*/


/*
===============================================================================
1. CUSTOMERS
===============================================================================
*/

PRINT '=============================================================';
PRINT 'QUALITY CHECK: CUSTOMERS';
PRINT '=============================================================';

-- 1.1 Total records
SELECT COUNT_BIG(*) AS total_records
FROM silver.customers;


-- 1.2 Duplicate customer IDs
SELECT
    customer_id,
    COUNT(*) AS duplicate_count
FROM silver.customers
GROUP BY customer_id
HAVING COUNT(*) > 1;


-- 1.3 NULL values in required columns
SELECT *
FROM silver.customers
WHERE customer_id IS NULL
   OR customer_unique_id IS NULL
   OR customer_zip_code_prefix IS NULL
   OR customer_city IS NULL
   OR customer_state IS NULL;


-- 1.4 Invalid customer ID length
SELECT *
FROM silver.customers
WHERE LEN(customer_id) <> 32;


-- 1.5 Invalid customer state length
SELECT *
FROM silver.customers
WHERE LEN(customer_state) <> 2;


-- 1.6 Invalid ZIP code length
SELECT *
FROM silver.customers
WHERE LEN(customer_zip_code_prefix) > 5;


/*
===============================================================================
2. ORDERS
===============================================================================
*/

PRINT '=============================================================';
PRINT 'QUALITY CHECK: ORDERS';
PRINT '=============================================================';

-- 2.1 Total records
SELECT COUNT_BIG(*) AS total_records
FROM silver.orders;


-- 2.2 Duplicate order IDs
SELECT
    order_id,
    COUNT(*) AS duplicate_count
FROM silver.orders
GROUP BY order_id
HAVING COUNT(*) > 1;


-- 2.3 NULL values in required columns
SELECT *
FROM silver.orders
WHERE order_id IS NULL
   OR customer_id IS NULL
   OR order_status IS NULL
   OR order_purchase_timestamp IS NULL
   OR is_date_sequence_valid IS NULL;


-- 2.4 Invalid order ID length
SELECT *
FROM silver.orders
WHERE LEN(order_id) <> 32;


-- 2.5 Invalid customer references
SELECT
    o.order_id,
    o.customer_id
FROM silver.orders o
LEFT JOIN silver.customers c
    ON o.customer_id = c.customer_id
WHERE c.customer_id IS NULL;


-- 2.6 Invalid order statuses
SELECT *
FROM silver.orders
WHERE order_status NOT IN (
    'approved',
    'canceled',
    'created',
    'delivered',
    'invoiced',
    'processing',
    'shipped',
    'unavailable'
);


-- 2.7 Date sequence anomalies
SELECT *
FROM silver.orders
WHERE is_date_sequence_valid = 0;


-- 2.8 Delivered orders without customer delivery timestamp
SELECT *
FROM silver.orders
WHERE order_status = 'delivered'
  AND order_delivered_customer_date IS NULL;


/*
===============================================================================
3. ORDER ITEMS
===============================================================================
*/

PRINT '=============================================================';
PRINT 'QUALITY CHECK: ORDER ITEMS';
PRINT '=============================================================';

-- 3.1 Total records
SELECT COUNT_BIG(*) AS total_records
FROM silver.order_items;


-- 3.2 Duplicate composite primary keys
SELECT
    order_id,
    order_item_id,
    COUNT(*) AS duplicate_count
FROM silver.order_items
GROUP BY
    order_id,
    order_item_id
HAVING COUNT(*) > 1;


-- 3.3 NULL values in required columns
SELECT *
FROM silver.order_items
WHERE order_id IS NULL
   OR order_item_id IS NULL
   OR product_id IS NULL
   OR seller_id IS NULL
   OR shipping_limit_date IS NULL
   OR price IS NULL
   OR freight_value IS NULL;


-- 3.4 Invalid order references
SELECT
    oi.order_id
FROM silver.order_items oi
LEFT JOIN silver.orders o
    ON oi.order_id = o.order_id
WHERE o.order_id IS NULL;


-- 3.5 Invalid product references
SELECT
    oi.product_id
FROM silver.order_items oi
LEFT JOIN silver.products p
    ON oi.product_id = p.product_id
WHERE p.product_id IS NULL;


-- 3.6 Invalid seller references
SELECT
    oi.seller_id
FROM silver.order_items oi
LEFT JOIN silver.sellers s
    ON oi.seller_id = s.seller_id
WHERE s.seller_id IS NULL;


-- 3.7 Invalid item IDs
SELECT *
FROM silver.order_items
WHERE order_item_id <= 0;


-- 3.8 Negative prices or freight values
SELECT *
FROM silver.order_items
WHERE price < 0
   OR freight_value < 0;


/*
===============================================================================
4. ORDER PAYMENTS
===============================================================================
*/

PRINT '=============================================================';
PRINT 'QUALITY CHECK: ORDER PAYMENTS';
PRINT '=============================================================';

-- 4.1 Total records
SELECT COUNT_BIG(*) AS total_records
FROM silver.order_payments;


-- 4.2 Duplicate composite primary keys
SELECT
    order_id,
    payment_sequential,
    COUNT(*) AS duplicate_count
FROM silver.order_payments
GROUP BY
    order_id,
    payment_sequential
HAVING COUNT(*) > 1;


-- 4.3 NULL values in required columns
SELECT *
FROM silver.order_payments
WHERE order_id IS NULL
   OR payment_sequential IS NULL
   OR payment_type IS NULL
   OR payment_installments IS NULL
   OR payment_value IS NULL;


-- 4.4 Invalid order references
SELECT
    p.order_id
FROM silver.order_payments p
LEFT JOIN silver.orders o
    ON p.order_id = o.order_id
WHERE o.order_id IS NULL;


-- 4.5 Invalid payment types
SELECT *
FROM silver.order_payments
WHERE payment_type NOT IN (
    'credit_card',
    'boleto',
    'voucher',
    'debit_card',
    'not_defined'
);


-- 4.6 Invalid payment sequence
-- Sequences do not need to be continuous.
SELECT *
FROM silver.order_payments
WHERE payment_sequential <= 0;


-- 4.7 Invalid installment values
SELECT *
FROM silver.order_payments
WHERE payment_installments < 1;


-- 4.8 Negative payment values
SELECT *
FROM silver.order_payments
WHERE payment_value < 0;


/*
===============================================================================
5. ORDER REVIEWS
===============================================================================
*/

PRINT '=============================================================';
PRINT 'QUALITY CHECK: ORDER REVIEWS';
PRINT '=============================================================';

-- 5.1 Total records
SELECT COUNT_BIG(*) AS total_records
FROM silver.order_reviews;


-- 5.2 Duplicate review IDs
SELECT
    review_id,
    COUNT(*) AS duplicate_count
FROM silver.order_reviews
GROUP BY review_id
HAVING COUNT(*) > 1;


-- 5.3 NULL values in required columns
SELECT *
FROM silver.order_reviews
WHERE review_id IS NULL
   OR order_id IS NULL
   OR review_score IS NULL
   OR review_creation_date IS NULL
   OR review_answer_timestamp IS NULL;


-- 5.4 Invalid review ID length
SELECT *
FROM silver.order_reviews
WHERE LEN(review_id) <> 32;


-- 5.5 Invalid order references
SELECT
    r.review_id,
    r.order_id
FROM silver.order_reviews r
LEFT JOIN silver.orders o
    ON r.order_id = o.order_id
WHERE o.order_id IS NULL;


-- 5.6 Invalid review scores
SELECT *
FROM silver.order_reviews
WHERE review_score NOT BETWEEN 1 AND 5;


-- 5.7 Answer timestamp before review creation
SELECT *
FROM silver.order_reviews
WHERE review_answer_timestamp < review_creation_date;


/*
===============================================================================
6. PRODUCTS
===============================================================================
*/

PRINT '=============================================================';
PRINT 'QUALITY CHECK: PRODUCTS';
PRINT '=============================================================';

-- 6.1 Total records
SELECT COUNT_BIG(*) AS total_records
FROM silver.products;


-- 6.2 Duplicate product IDs
SELECT
    product_id,
    COUNT(*) AS duplicate_count
FROM silver.products
GROUP BY product_id
HAVING COUNT(*) > 1;


-- 6.3 NULL values in required columns
SELECT *
FROM silver.products
WHERE product_id IS NULL;


-- 6.4 Invalid product ID length
SELECT *
FROM silver.products
WHERE LEN(product_id) <> 32;


-- 6.5 Negative product measurements
SELECT *
FROM silver.products
WHERE product_name_length < 0
   OR product_description_length < 0
   OR product_photos_qty < 0
   OR product_weight_g < 0
   OR product_length_cm < 0
   OR product_height_cm < 0
   OR product_width_cm < 0;


-- 6.6 Products with missing category
SELECT *
FROM silver.products
WHERE product_category_name IS NULL;


-- 6.7 Product categories without English translation
SELECT
    p.product_category_name,
    COUNT(*) AS product_count
FROM silver.products p
LEFT JOIN silver.category_translation ct
    ON p.product_category_name = ct.product_category_name
WHERE p.product_category_name IS NOT NULL
  AND ct.product_category_name IS NULL
GROUP BY p.product_category_name;


/*
===============================================================================
7. SELLERS
===============================================================================
*/

PRINT '=============================================================';
PRINT 'QUALITY CHECK: SELLERS';
PRINT '=============================================================';

-- 7.1 Total records
SELECT COUNT_BIG(*) AS total_records
FROM silver.sellers;


-- 7.2 Duplicate seller IDs
SELECT
    seller_id,
    COUNT(*) AS duplicate_count
FROM silver.sellers
GROUP BY seller_id
HAVING COUNT(*) > 1;


-- 7.3 NULL values in required columns
SELECT *
FROM silver.sellers
WHERE seller_id IS NULL
   OR seller_zip_code_prefix IS NULL
   OR seller_city IS NULL
   OR seller_state IS NULL;


-- 7.4 Invalid seller ID length
SELECT *
FROM silver.sellers
WHERE LEN(seller_id) <> 32;


-- 7.5 Invalid seller state length
SELECT *
FROM silver.sellers
WHERE LEN(seller_state) <> 2;


-- 7.6 Invalid ZIP code length
SELECT *
FROM silver.sellers
WHERE LEN(seller_zip_code_prefix) > 5;


/*
===============================================================================
8. GEOLOCATION
===============================================================================
*/

PRINT '=============================================================';
PRINT 'QUALITY CHECK: GEOLOCATION';
PRINT '=============================================================';

-- 8.1 Total records
SELECT COUNT_BIG(*) AS total_records
FROM silver.geolocation;


-- 8.2 NULL values in required columns
SELECT *
FROM silver.geolocation
WHERE geolocation_zip_code_prefix IS NULL
   OR geolocation_lat IS NULL
   OR geolocation_lng IS NULL
   OR geolocation_city IS NULL
   OR geolocation_state IS NULL;


-- 8.3 Invalid latitude range
SELECT *
FROM silver.geolocation
WHERE geolocation_lat NOT BETWEEN -90 AND 90;


-- 8.4 Invalid longitude range
SELECT *
FROM silver.geolocation
WHERE geolocation_lng NOT BETWEEN -180 AND 180;


-- 8.5 Invalid state length
SELECT *
FROM silver.geolocation
WHERE LEN(geolocation_state) <> 2;


-- 8.6 Invalid ZIP code length
SELECT *
FROM silver.geolocation
WHERE LEN(geolocation_zip_code_prefix) > 5;


-- 8.7 Duplicate geolocation observations
-- Multiple observations per ZIP code are expected.
-- This checks exact duplicate coordinate/location combinations.
SELECT
    geolocation_zip_code_prefix,
    geolocation_lat,
    geolocation_lng,
    geolocation_city,
    geolocation_state,
    COUNT(*) AS duplicate_count
FROM silver.geolocation
GROUP BY
    geolocation_zip_code_prefix,
    geolocation_lat,
    geolocation_lng,
    geolocation_city,
    geolocation_state
HAVING COUNT(*) > 1;


/*
===============================================================================
9. CATEGORY TRANSLATION
===============================================================================
*/

PRINT '=============================================================';
PRINT 'QUALITY CHECK: CATEGORY TRANSLATION';
PRINT '=============================================================';

-- 9.1 Total records
SELECT COUNT_BIG(*) AS total_records
FROM silver.category_translation;


-- 9.2 Duplicate Portuguese category names
SELECT
    product_category_name,
    COUNT(*) AS duplicate_count
FROM silver.category_translation
GROUP BY product_category_name
HAVING COUNT(*) > 1;


-- 9.3 Duplicate English category names
-- This is informational: multiple Portuguese categories may
-- legitimately map to the same English category.
SELECT
    product_category_name_english,
    COUNT(*) AS category_count
FROM silver.category_translation
GROUP BY product_category_name_english
HAVING COUNT(*) > 1;


-- 9.4 NULL or empty category names
SELECT *
FROM silver.category_translation
WHERE product_category_name IS NULL
   OR product_category_name_english IS NULL
   OR TRIM(product_category_name) = ''
   OR TRIM(product_category_name_english) = '';


/*
===============================================================================
END OF SILVER QUALITY CHECKS
===============================================================================
*/

PRINT '=============================================================';
PRINT 'SILVER QUALITY CHECKS COMPLETED';
PRINT '=============================================================';
GO
