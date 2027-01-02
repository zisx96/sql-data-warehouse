/*
===============================================================================
GOLD LAYER QUALITY CHECKS
===============================================================================

Project:
    Olist SQL Data Warehouse

Purpose:
    Validate the Gold dimensions, facts, and analytical report views.

Architecture:
    Gold contains views only. These checks are read-only SELECT statements.

Execution:
    1. Run after all Gold views have been created.
    2. Review each result set independently.
    3. Queries designed as exception checks should return zero rows unless
       otherwise documented.
    4. Count and reconciliation queries should match the expected results
       documented in validation_results.md.

Important:
    - Fact grains must be preserved.
    - Payment value must not be confused with sales revenue.
    - Reviews must not be multiplied by joining directly to order items.
    - LEFT JOINs in geography reports preserve unmatched sellers/customers.
===============================================================================
*/


/*
===============================================================================
1. DIMENSION QUALITY CHECKS
===============================================================================
*/

-- 1.1 Customer dimension: one row per customer_id.
SELECT customer_id, COUNT(*) AS duplicate_count
FROM gold.dim_customers
GROUP BY customer_id
HAVING COUNT(*) > 1;

SELECT *
FROM gold.dim_customers
WHERE customer_id IS NULL
   OR customer_unique_id IS NULL;


-- 1.2 Product dimension: one row per product_id.
SELECT product_id, COUNT(*) AS duplicate_count
FROM gold.dim_products
GROUP BY product_id
HAVING COUNT(*) > 1;

SELECT *
FROM gold.dim_products
WHERE product_id IS NULL;


-- 1.3 Seller dimension: one row per seller_id.
SELECT seller_id, COUNT(*) AS duplicate_count
FROM gold.dim_sellers
GROUP BY seller_id
HAVING COUNT(*) > 1;

SELECT *
FROM gold.dim_sellers
WHERE seller_id IS NULL;


-- 1.4 Date dimension: one row per full_date.
SELECT full_date, COUNT(*) AS duplicate_count
FROM gold.dim_date
GROUP BY full_date
HAVING COUNT(*) > 1;

SELECT *
FROM gold.dim_date
WHERE full_date IS NULL;


-- 1.5 Payment type dimension: one row per payment_type.
SELECT payment_type, COUNT(*) AS duplicate_count
FROM gold.dim_payment_type
GROUP BY payment_type
HAVING COUNT(*) > 1;

SELECT *
FROM gold.dim_payment_type
WHERE payment_type IS NULL;


-- 1.6 Geolocation dimension: one row per ZIP prefix.
SELECT zip_code_prefix, COUNT(*) AS duplicate_count
FROM gold.dim_geolocation
GROUP BY zip_code_prefix
HAVING COUNT(*) > 1;

SELECT *
FROM gold.dim_geolocation
WHERE zip_code_prefix IS NULL
   OR state IS NULL
   OR latitude IS NULL
   OR longitude IS NULL
   OR latitude NOT BETWEEN -90 AND 90
   OR longitude NOT BETWEEN -180 AND 180;


-- Dimension row counts.
SELECT 'dim_customers' AS object_name, COUNT(*) AS total_rows
FROM gold.dim_customers
UNION ALL
SELECT 'dim_products', COUNT(*) FROM gold.dim_products
UNION ALL
SELECT 'dim_sellers', COUNT(*) FROM gold.dim_sellers
UNION ALL
SELECT 'dim_date', COUNT(*) FROM gold.dim_date
UNION ALL
SELECT 'dim_payment_type', COUNT(*) FROM gold.dim_payment_type
UNION ALL
SELECT 'dim_geolocation', COUNT(*) FROM gold.dim_geolocation;


/*
===============================================================================
2. FACT QUALITY CHECKS
===============================================================================
*/

-- 2.1 Sales fact: one row per (order_id, order_item_id).
SELECT order_id, order_item_id, COUNT(*) AS duplicate_count
FROM gold.fact_sales
GROUP BY order_id, order_item_id
HAVING COUNT(*) > 1;

SELECT *
FROM gold.fact_sales
WHERE order_id IS NULL
   OR order_item_id IS NULL;

-- Sales fact references must resolve to dimensions.
SELECT f.product_id
FROM gold.fact_sales f
LEFT JOIN gold.dim_products d ON f.product_id = d.product_id
WHERE d.product_id IS NULL;

SELECT f.seller_id
FROM gold.fact_sales f
LEFT JOIN gold.dim_sellers d ON f.seller_id = d.seller_id
WHERE d.seller_id IS NULL;

SELECT f.customer_id
FROM gold.fact_sales f
LEFT JOIN gold.dim_customers d ON f.customer_id = d.customer_id
WHERE d.customer_id IS NULL;


-- 2.2 Orders fact: one row per order_id.
SELECT order_id, COUNT(*) AS duplicate_count
FROM gold.fact_orders
GROUP BY order_id
HAVING COUNT(*) > 1;

SELECT *
FROM gold.fact_orders
WHERE order_id IS NULL;

SELECT f.customer_id
FROM gold.fact_orders f
LEFT JOIN gold.dim_customers d ON f.customer_id = d.customer_id
WHERE d.customer_id IS NULL;


-- 2.3 Payments fact: one row per (order_id, payment_sequential).
SELECT order_id, payment_sequential, COUNT(*) AS duplicate_count
FROM gold.fact_payments
GROUP BY order_id, payment_sequential
HAVING COUNT(*) > 1;

SELECT *
FROM gold.fact_payments
WHERE order_id IS NULL
   OR payment_sequential IS NULL;

SELECT f.payment_type
FROM gold.fact_payments f
LEFT JOIN gold.dim_payment_type d ON f.payment_type = d.payment_type
WHERE d.payment_type IS NULL;


-- 2.4 Reviews fact: one row per (review_id, order_id).
SELECT review_id, order_id, COUNT(*) AS duplicate_count
FROM gold.fact_reviews
GROUP BY review_id, order_id
HAVING COUNT(*) > 1;

SELECT *
FROM gold.fact_reviews
WHERE review_id IS NULL
   OR order_id IS NULL;

-- Review scores should be within the source scoring scale.
SELECT *
FROM gold.fact_reviews
WHERE review_score NOT BETWEEN 1 AND 5;


-- Fact row counts and financial totals.
SELECT
    'fact_sales' AS object_name,
    COUNT(*) AS total_rows,
    SUM(price) AS total_sales_revenue,
    SUM(freight_value) AS total_freight_value
FROM gold.fact_sales
UNION ALL
SELECT
    'fact_orders',
    COUNT(*),
    SUM(total_sales_revenue),
    SUM(total_freight_value)
FROM gold.fact_orders;

SELECT
    COUNT(*) AS total_payment_transactions,
    SUM(payment_value) AS total_payment_value
FROM gold.fact_payments;

SELECT
    COUNT(*) AS total_reviews,
    CAST(AVG(CAST(review_score AS DECIMAL(10,2))) AS DECIMAL(10,2))
        AS average_review_score
FROM gold.fact_reviews;


/*
===============================================================================
3. FACT GRAIN AND AGGREGATION RECONCILIATION
===============================================================================
*/

-- 3.1 Sales item count and financial reconciliation.
SELECT
    (SELECT COUNT(*) FROM gold.fact_sales) AS fact_sales_rows,
    (SELECT COUNT(*) FROM silver.order_items) AS silver_order_item_rows,
    (SELECT SUM(price) FROM gold.fact_sales) AS gold_sales_revenue,
    (SELECT SUM(price) FROM silver.order_items) AS silver_sales_revenue,
    (SELECT SUM(freight_value) FROM gold.fact_sales) AS gold_freight_value,
    (SELECT SUM(freight_value) FROM silver.order_items) AS silver_freight_value;


-- 3.2 Orders count reconciliation.
SELECT
    (SELECT COUNT(*) FROM gold.fact_orders) AS gold_orders,
    (SELECT COUNT(*) FROM silver.orders) AS silver_orders;


-- 3.3 Payment transaction and value reconciliation.
SELECT
    (SELECT COUNT(*) FROM gold.fact_payments) AS gold_payment_transactions,
    (SELECT COUNT(*) FROM silver.order_payments) AS silver_payment_transactions,
    (SELECT SUM(payment_value) FROM gold.fact_payments) AS gold_payment_value,
    (SELECT SUM(payment_value) FROM silver.order_payments) AS silver_payment_value;


-- 3.4 Review count reconciliation.
SELECT
    (SELECT COUNT(*) FROM gold.fact_reviews) AS gold_reviews,
    (SELECT COUNT(*) FROM silver.order_reviews) AS silver_reviews;


-- 3.5 Order-level item aggregates must reconcile to the sales fact.
WITH ItemSummary AS
(
    SELECT
        order_id,
        COUNT(*) AS expected_total_items,
        SUM(price) AS expected_sales_revenue,
        SUM(freight_value) AS expected_freight_value
    FROM gold.fact_sales
    GROUP BY order_id
)
SELECT
    o.order_id,
    o.total_items,
    i.expected_total_items,
    o.total_sales_revenue,
    i.expected_sales_revenue,
    o.total_freight_value,
    i.expected_freight_value
FROM gold.fact_orders o
INNER JOIN ItemSummary i ON o.order_id = i.order_id
WHERE o.total_items <> i.expected_total_items
   OR o.total_sales_revenue <> i.expected_sales_revenue
   OR o.total_freight_value <> i.expected_freight_value;


/*
===============================================================================
4. ANALYTICAL REPORT QUALITY CHECKS
===============================================================================
*/

-- 4.1 Sales report: monthly revenue and freight reconciliation.
WITH ExpectedMonthlySales AS
(
    SELECT
        YEAR(order_purchase_timestamp) AS sales_year,
        MONTH(order_purchase_timestamp) AS sales_month,
        SUM(price) AS expected_sales_revenue,
        SUM(freight_value) AS expected_freight_value,
        COUNT(DISTINCT order_id) AS expected_orders,
        COUNT(*) AS expected_items
    FROM gold.fact_sales
    GROUP BY
        YEAR(order_purchase_timestamp),
        MONTH(order_purchase_timestamp)
)
SELECT
    COALESCE(r.sales_year, e.sales_year) AS sales_year,
    COALESCE(r.sales_month, e.sales_month) AS sales_month,
    r.total_sales_revenue,
    e.expected_sales_revenue,
    r.total_freight_value,
    e.expected_freight_value,
    r.total_orders,
    e.expected_orders,
    r.total_items_sold,
    e.expected_items
FROM gold.report_sales r
FULL OUTER JOIN ExpectedMonthlySales e
    ON r.sales_year = e.sales_year
   AND r.sales_month = e.sales_month
WHERE r.sales_year IS NULL
   OR e.sales_year IS NULL
   OR r.total_sales_revenue <> e.expected_sales_revenue
   OR r.total_freight_value <> e.expected_freight_value
   OR r.total_orders <> e.expected_orders
   OR r.total_items_sold <> e.expected_items;


-- 4.2 Customer report: one row per unique customer.
SELECT customer_unique_id, COUNT(*) AS duplicate_count
FROM gold.report_customers
GROUP BY customer_unique_id
HAVING COUNT(*) > 1;

SELECT
    (SELECT COUNT(DISTINCT customer_unique_id)
     FROM gold.dim_customers) AS expected_unique_customers,
    (SELECT COUNT(*) FROM gold.report_customers) AS report_customers;

SELECT
    (SELECT COUNT(*)
     FROM
     (
         SELECT customer_unique_id
         FROM gold.fact_orders o
         INNER JOIN gold.dim_customers c
             ON o.customer_id = c.customer_id
         GROUP BY customer_unique_id
         HAVING COUNT(DISTINCT order_id) >= 2
     ) AS RepeatCustomers) AS expected_repeat_customers,
    (SELECT SUM(is_repeat_customer)
     FROM gold.report_customers) AS report_repeat_customers;


-- 4.3 Product report: one row per product.
SELECT product_id, COUNT(*) AS duplicate_count
FROM gold.report_products
GROUP BY product_id
HAVING COUNT(*) > 1;

SELECT
    (SELECT COUNT(*) FROM gold.dim_products) AS expected_products,
    (SELECT COUNT(*) FROM gold.report_products) AS report_products;

SELECT
    (SELECT SUM(total_items_sold) FROM gold.report_products)
        AS report_items_sold,
    (SELECT COUNT(*) FROM gold.fact_sales)
        AS expected_items_sold,
    (SELECT SUM(total_sales_revenue) FROM gold.report_products)
        AS report_sales_revenue,
    (SELECT SUM(price) FROM gold.fact_sales)
        AS expected_sales_revenue;


-- 4.4 Seller report: one row per seller.
SELECT seller_id, COUNT(*) AS duplicate_count
FROM gold.report_sellers
GROUP BY seller_id
HAVING COUNT(*) > 1;

SELECT
    (SELECT COUNT(*) FROM gold.dim_sellers) AS expected_sellers,
    (SELECT COUNT(*) FROM gold.report_sellers) AS report_sellers;

SELECT
    (SELECT SUM(total_items_sold) FROM gold.report_sellers)
        AS report_items_sold,
    (SELECT COUNT(*) FROM gold.fact_sales)
        AS expected_items_sold,
    (SELECT SUM(total_sales_revenue) FROM gold.report_sellers)
        AS report_sales_revenue,
    (SELECT SUM(price) FROM gold.fact_sales)
        AS expected_sales_revenue;


-- 4.5 Payment report: one row per payment_type.
SELECT payment_type, COUNT(*) AS duplicate_count
FROM gold.report_payments
GROUP BY payment_type
HAVING COUNT(*) > 1;

SELECT
    (SELECT COUNT(DISTINCT payment_type) FROM gold.fact_payments)
        AS expected_payment_types,
    (SELECT COUNT(*) FROM gold.report_payments)
        AS report_payment_types;

SELECT
    (SELECT SUM(total_payment_transactions) FROM gold.report_payments)
        AS report_transactions,
    (SELECT COUNT(*) FROM gold.fact_payments)
        AS expected_transactions,
    (SELECT SUM(total_payment_value) FROM gold.report_payments)
        AS report_payment_value,
    (SELECT SUM(payment_value) FROM gold.fact_payments)
        AS expected_payment_value;

SELECT SUM(payment_value_percentage) AS total_payment_percentage
FROM gold.report_payments;
-- Expected approximately 100.00; small differences are caused by rounding.


-- 4.6 Delivery report: one row per order.
SELECT order_id, COUNT(*) AS duplicate_count
FROM gold.report_delivery
GROUP BY order_id
HAVING COUNT(*) > 1;

SELECT
    (SELECT COUNT(*) FROM gold.fact_orders) AS expected_orders,
    (SELECT COUNT(*) FROM gold.report_delivery) AS report_orders;

SELECT
    delivery_status,
    COUNT(*) AS order_count
FROM gold.report_delivery
GROUP BY delivery_status
ORDER BY delivery_status;

SELECT
    CAST(
        SUM(CASE WHEN delivery_status = 'on_time' THEN 1.0 ELSE 0 END)
        * 100.0
        / NULLIF(
            SUM(CASE WHEN delivery_status IN ('on_time', 'late')
                     THEN 1 ELSE 0 END), 0
        )
        AS DECIMAL(10,2)
    ) AS on_time_delivery_rate
FROM gold.report_delivery;


-- 4.7 Review report: preserve composite review grain.
SELECT review_id, order_id, COUNT(*) AS duplicate_count
FROM gold.report_reviews
GROUP BY review_id, order_id
HAVING COUNT(*) > 1;

SELECT
    (SELECT COUNT(*) FROM gold.fact_reviews) AS expected_reviews,
    (SELECT COUNT(*) FROM gold.report_reviews) AS report_reviews;

SELECT
    review_category,
    COUNT(*) AS review_count
FROM gold.report_reviews
GROUP BY review_category
ORDER BY review_category;

SELECT
    COUNT(*) AS total_reviews,
    CAST(AVG(CAST(review_score AS DECIMAL(10,2)))
         AS DECIMAL(10,2)) AS average_review_score,
    SUM(is_positive_review) AS positive_reviews,
    SUM(is_neutral_review) AS neutral_reviews,
    SUM(is_negative_review) AS negative_reviews,
    SUM(has_comment) AS reviews_with_comments
FROM gold.report_reviews;


-- 4.8 Customer geography report: one row per customer_id.
SELECT customer_id, COUNT(*) AS duplicate_count
FROM gold.report_customers_geography
GROUP BY customer_id
HAVING COUNT(*) > 1;

SELECT
    (SELECT COUNT(*) FROM gold.dim_customers) AS expected_customers,
    (SELECT COUNT(*) FROM gold.report_customers_geography)
        AS report_customers;

SELECT
    COUNT(*) AS total_customers,
    SUM(CASE WHEN latitude IS NOT NULL
              AND longitude IS NOT NULL THEN 1 ELSE 0 END) AS matched_customers,
    SUM(CASE WHEN latitude IS NULL
              OR longitude IS NULL THEN 1 ELSE 0 END) AS unmatched_customers
FROM gold.report_customers_geography;


-- 4.9 Seller geography report: one row per seller_id.
SELECT seller_id, COUNT(*) AS duplicate_count
FROM gold.report_sellers_geography
GROUP BY seller_id
HAVING COUNT(*) > 1;

SELECT
    (SELECT COUNT(*) FROM gold.dim_sellers) AS expected_sellers,
    (SELECT COUNT(*) FROM gold.report_sellers_geography)
        AS report_sellers;

SELECT
    COUNT(*) AS total_sellers,
    SUM(CASE WHEN latitude IS NOT NULL
              AND longitude IS NOT NULL THEN 1 ELSE 0 END) AS matched_sellers,
    SUM(CASE WHEN latitude IS NULL
              OR longitude IS NULL THEN 1 ELSE 0 END) AS unmatched_sellers
FROM gold.report_sellers_geography;


/*
===============================================================================
5. BUSINESS RULE RECONCILIATION
===============================================================================
*/

-- 5.1 Sales revenue and payment value are separate business measures.
SELECT
    (SELECT SUM(price) FROM gold.fact_sales) AS sales_revenue,
    (SELECT SUM(payment_value) FROM gold.fact_payments) AS payment_value;

-- These totals are not expected to be equal:
-- sales revenue is based on order item prices;
-- payment value is based on payment transactions.


-- 5.2 Review sentiment percentages.
SELECT
    CAST(
        SUM(is_positive_review) * 100.0 / NULLIF(COUNT(*), 0)
        AS DECIMAL(10,2)
    ) AS positive_review_percentage,
    CAST(
        SUM(is_neutral_review) * 100.0 / NULLIF(COUNT(*), 0)
        AS DECIMAL(10,2)
    ) AS neutral_review_percentage,
    CAST(
        SUM(is_negative_review) * 100.0 / NULLIF(COUNT(*), 0)
        AS DECIMAL(10,2)
    ) AS negative_review_percentage
FROM gold.report_reviews;


-- 5.3 Product and seller order associations can exceed distinct orders.
-- This is expected because an order can contain multiple products and sellers.
SELECT
    COUNT(DISTINCT order_id) AS distinct_orders,
    COUNT(*) AS order_item_rows
FROM gold.fact_sales;

