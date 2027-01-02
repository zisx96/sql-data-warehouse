
/*
===============================================================================
Gold Report: Product and Category Analytics
===============================================================================

Object:
    View: gold.report_products

Purpose:
    Analyze product-level sales performance and category contribution.

Sources:
    gold.dim_products
    gold.fact_sales

Target:
    gold.report_products

Grain:
    One row per product_id.

Business KPIs:
    1. Total Items Sold
    2. Total Orders
    3. Total Sales Revenue
    4. Total Freight Value
    5. Total Item Value
    6. Average Selling Price

Business Rules:
    1. Each product is represented by one product_id.
    2. Quantity sold is calculated by counting order-item records.
    3. Orders are counted using distinct order_id.
    4. Sales revenue is calculated using item price.
    5. Freight value is reported separately.
    6. Total item value includes sales revenue and freight.
    7. Average selling price is calculated using total sales revenue
       divided by total items sold.
    8. Products without sales are retained with zero sales metrics.
    9. Category names are obtained from the product dimension.

===============================================================================
*/

CREATE OR ALTER VIEW gold.report_products AS

SELECT
    -- Product Identifiers
    p.product_id,

    -- Product Category
    p.product_category_name,
    p.product_category_name_english,

    -- Product Sales Metrics
    COUNT(fs.order_item_id) AS total_items_sold,
    COUNT(DISTINCT fs.order_id) AS total_orders,

    -- Revenue Metrics
    COALESCE(SUM(fs.price), 0) AS total_sales_revenue,
    COALESCE(SUM(fs.freight_value), 0) AS total_freight_value,
    COALESCE(SUM(fs.total_item_value), 0) AS total_item_value,

    -- Average Selling Price
    CAST(
        SUM(fs.price) / NULLIF(COUNT(fs.order_item_id), 0)
        AS DECIMAL(18,2)
    ) AS average_selling_price

FROM gold.dim_products AS p

LEFT JOIN gold.fact_sales AS fs
    ON p.product_id = fs.product_id

GROUP BY
    p.product_id,
    p.product_category_name,
    p.product_category_name_english;
GO
