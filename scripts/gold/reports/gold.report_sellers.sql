
/*
===============================================================================
Gold Report: Seller Performance
===============================================================================

Object:
    View: gold.report_sellers

Purpose:
    Analyze seller sales performance, order activity, and revenue contribution.

Sources:
    gold.dim_sellers
    gold.fact_sales

Target:
    gold.report_sellers

Grain:
    One row per seller_id.

Business KPIs:
    1. Total Items Sold
    2. Total Orders Handled
    3. Total Sales Revenue
    4. Total Freight Value
    5. Total Item Value
    6. Average Revenue Per Order

Business Rules:
    1. Each seller is represented by one seller_id.
    2. Items sold are counted using order-item records.
    3. Orders handled are counted using distinct order_id.
    4. Sales revenue is calculated using item price.
    5. Freight value is reported separately.
    6. Total item value includes sales revenue and freight.
    7. Average revenue per order is calculated using sales revenue
       divided by distinct orders.
    8. Sellers without sales are retained with zero sales metrics.

===============================================================================
*/

CREATE OR ALTER VIEW gold.report_sellers AS

SELECT
    -- Seller Identifiers
    s.seller_id,

    -- Seller Location
    s.seller_zip_code_prefix,
    s.seller_city,
    s.seller_state,

    -- Sales Metrics
    COUNT(fs.order_item_id) AS total_items_sold,
    COUNT(DISTINCT fs.order_id) AS total_orders,

    -- Revenue Metrics
    COALESCE(SUM(fs.price), 0) AS total_sales_revenue,
    COALESCE(SUM(fs.freight_value), 0) AS total_freight_value,
    COALESCE(SUM(fs.total_item_value), 0) AS total_item_value,

    -- Average Revenue Per Order
    CAST(
        SUM(fs.price) / NULLIF(COUNT(DISTINCT fs.order_id), 0)
        AS DECIMAL(18,2)
    ) AS average_revenue_per_order

FROM gold.dim_sellers AS s

LEFT JOIN gold.fact_sales AS fs
    ON s.seller_id = fs.seller_id

GROUP BY
    s.seller_id,
    s.seller_zip_code_prefix,
    s.seller_city,
    s.seller_state;
GO
