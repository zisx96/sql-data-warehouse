
/*
===============================================================================
Gold Report: Sales Performance
===============================================================================

Object:
    View: gold.report_sales

Purpose:
    Provide monthly sales performance metrics to support business analysis
    and reporting.

Source:
    gold.fact_sales

Target:
    gold.report_sales

Grain:
    One row per order purchase month.

Business KPIs:
    1. Total Sales Revenue
    2. Total Freight Value
    3. Total Item Value
    4. Total Orders
    5. Total Items Sold
    6. Average Order Value

Business Rules:
    1. Sales revenue is calculated using item price.
    2. Freight value is reported separately from sales revenue.
    3. Total item value includes sales revenue and freight value.
    4. Orders are counted using distinct order_id.
    5. Items sold are counted using order-item records.
    6. Average order value is calculated as total sales revenue
       divided by the number of distinct orders.
    7. All order statuses are included.

===============================================================================
*/

CREATE OR ALTER VIEW gold.report_sales AS

SELECT
    -- Reporting Period
    YEAR(order_date) AS sales_year,
    MONTH(order_date) AS sales_month,
    DATENAME(MONTH, order_date) AS month_name,

    -- Sales Metrics
    SUM(price) AS total_sales_revenue,
    SUM(freight_value) AS total_freight_value,
    SUM(total_item_value) AS total_item_value,

    -- Order Metrics
    COUNT(DISTINCT order_id) AS total_orders,
    COUNT(*) AS total_items_sold,

    -- Average Order Value
    CAST(
        SUM(price) / NULLIF(COUNT(DISTINCT order_id), 0)
        AS DECIMAL(18,2)
    ) AS average_order_value

FROM gold.fact_sales

GROUP BY
    YEAR(order_date),
    MONTH(order_date),
    DATENAME(MONTH, order_date);
GO
