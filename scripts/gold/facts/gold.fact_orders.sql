
/*
===============================================================================
    View: gold.fact_orders
===============================================================================

    Purpose:
        Provides order-level metrics for analytical reporting.

    Sources:
        silver.orders
        silver.order_items
        silver.order_payments
        silver.order_reviews

    Grain:
        One row per order_id.

    Measures:
        - Total sales revenue
        - Total freight value
        - Total order value
        - Number of order items
        - Number of payment transactions
        - Total payment value
        - Average review score
        - Delivery duration
        - Delivery delay

    Notes:
        Each child table is aggregated separately before joining
        to prevent row multiplication.

===============================================================================
*/

CREATE OR ALTER VIEW gold.fact_orders AS

WITH ItemSummary AS
(
    SELECT
        order_id,
        COUNT(*) AS total_items,
        SUM(price) AS total_sales_revenue,
        SUM(freight_value) AS total_freight_value,
        SUM(price + freight_value) AS total_order_value
    FROM silver.order_items
    GROUP BY order_id
),
PaymentSummary AS
(
    SELECT
        order_id,
        COUNT(*) AS total_payment_transactions,
        SUM(payment_value) AS total_payment_value
    FROM silver.order_payments
    GROUP BY order_id
),
ReviewSummary AS
(
    SELECT
        order_id,
        COUNT(*) AS total_reviews,
        AVG(CAST(review_score AS DECIMAL(10,2))) AS average_review_score
    FROM silver.order_reviews
    GROUP BY order_id
)

SELECT
    -- Order identifiers
    o.order_id,
    o.customer_id,

    -- Order details
    o.order_status,
    o.order_purchase_timestamp,
    CAST(o.order_purchase_timestamp AS DATE) AS order_date,

    -- Item measures
    ISNULL(i.total_items, 0) AS total_items,
    i.total_sales_revenue,
    i.total_freight_value,
    i.total_order_value,

    -- Payment measures
    ISNULL(p.total_payment_transactions, 0) AS total_payment_transactions,
    p.total_payment_value,

    -- Review measures
    ISNULL(r.total_reviews, 0) AS total_reviews,
    r.average_review_score,

    -- Delivery dates
    o.order_delivered_customer_date AS actual_delivery_date,
    o.order_estimated_delivery_date AS estimated_delivery_date,

    o.is_date_sequence_valid,

    CASE
        WHEN o.is_date_sequence_valid = 1
         AND o.order_delivered_customer_date IS NOT NULL
         AND o.order_purchase_timestamp IS NOT NULL
        THEN CAST(
            DATEDIFF_BIG(
                MINUTE,
                o.order_purchase_timestamp,
                o.order_delivered_customer_date
            ) / 1440.0 AS DECIMAL(10,2)
        )
        ELSE NULL
    END AS delivery_duration_days,

    CASE
        WHEN o.is_date_sequence_valid <> 1 THEN NULL
        WHEN o.order_delivered_customer_date IS NULL
          OR o.order_estimated_delivery_date IS NULL THEN NULL
        WHEN o.order_delivered_customer_date <= o.order_estimated_delivery_date
            THEN 0
        ELSE CAST(
            DATEDIFF_BIG(
                MINUTE,
                o.order_estimated_delivery_date,
                o.order_delivered_customer_date
            ) / 1440.0 AS DECIMAL(10,2)
        )
    END AS delivery_delay_days

FROM silver.orders o
LEFT JOIN ItemSummary i
    ON o.order_id = i.order_id
LEFT JOIN PaymentSummary p
    ON o.order_id = p.order_id
LEFT JOIN ReviewSummary r
    ON o.order_id = r.order_id;

GO
