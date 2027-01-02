
/*
===============================================================================
Gold Report: Customer Analytics
===============================================================================

Object:
    View: gold.report_customers

Purpose:
    Analyze customer purchasing behavior, repeat purchases, and
    customer revenue contribution.

Source:
    gold.dim_customers
    gold.fact_orders

Target:
    gold.report_customers

Grain:
    One row per unique customer (customer_unique_id).

Business KPIs:
    1. Total Customer Records
    2. Total Orders
    3. Total Sales Revenue
    4. Average Order Value
    5. First Purchase Date
    6. Most Recent Purchase Date
    7. Repeat Customer Indicator

Business Rules:
    1. customer_unique_id identifies the actual customer.
    2. customer_id represents an individual customer record.
    3. Orders are counted using distinct order_id.
    4. Repeat customers are customers with at least two distinct orders.
    5. Sales revenue comes from fact_orders, not payment transactions.
    6. Customers are preserved using a LEFT JOIN.
    7. All order statuses are included.

===============================================================================
*/

CREATE OR ALTER VIEW gold.report_customers AS

SELECT
    -- Customer Identifier
    c.customer_unique_id,

    -- Customer Record Metrics
    COUNT(DISTINCT c.customer_id) AS total_customer_records,

    -- Order Metrics
    COUNT(DISTINCT o.order_id) AS total_orders,

    -- Revenue Metrics
    COALESCE(SUM(o.total_sales_revenue), 0) AS total_sales_revenue,

    CAST(
        COALESCE(SUM(o.total_sales_revenue), 0)
        / NULLIF(COUNT(DISTINCT o.order_id), 0)
        AS DECIMAL(18,2)
    ) AS average_order_value,

    -- Purchase History
    MIN(o.order_purchase_timestamp) AS first_purchase_date,
    MAX(o.order_purchase_timestamp) AS most_recent_purchase_date,

    -- Repeat Customer Indicator
    CASE
        WHEN COUNT(DISTINCT o.order_id) >= 2 THEN 1
        ELSE 0
    END AS is_repeat_customer

FROM gold.dim_customers AS c

LEFT JOIN gold.fact_orders AS o
    ON c.customer_id = o.customer_id

GROUP BY
    c.customer_unique_id;
GO
