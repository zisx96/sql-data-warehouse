
/*
===============================================================================
    View: gold.fact_sales
===============================================================================

    Purpose:
        Provides order-item-level sales information for analytical reporting.

    Sources:
        silver.order_items
        silver.orders

    Grain:
        One row per order item (order_id, order_item_id).

    Business Key:
        order_id + order_item_id

    Measures:
        - Product price
        - Freight value
        - Total item value
        - Delivery duration
        - On-time delivery indicator

===============================================================================
*/

CREATE OR ALTER VIEW gold.fact_sales AS

SELECT
    -- Order identifiers
    oi.order_id,
    oi.order_item_id,

    -- Dimension keys
    o.customer_id,
    oi.product_id,
    oi.seller_id,

    -- Order details
    o.order_status,
    o.order_purchase_timestamp,
    CAST(o.order_purchase_timestamp AS DATE) AS order_date,

    -- Sales measures
    oi.price,
    oi.freight_value,
    oi.price + oi.freight_value AS total_item_value,

    -- Delivery details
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
        WHEN o.order_status <> 'delivered' THEN NULL
        WHEN o.is_date_sequence_valid <> 1 THEN NULL
        WHEN o.order_delivered_customer_date IS NULL
          OR o.order_estimated_delivery_date IS NULL THEN NULL
        WHEN o.order_delivered_customer_date <= o.order_estimated_delivery_date
            THEN 1
        ELSE 0
    END AS is_on_time_delivery

FROM silver.order_items oi
INNER JOIN silver.orders o
    ON oi.order_id = o.order_id;

GO
