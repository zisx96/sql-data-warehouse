/*
===============================================================================
Gold View: gold.report_delivery
===============================================================================

Purpose:
    Provide order-level delivery performance analytics.

Grain:
    One row per order_id.

Source:
    gold.fact_orders

Business Rules:
    1. Only delivered orders are eligible for delivery performance evaluation.
    2. Delivery evaluation requires valid date sequence, actual delivery date,
       and estimated delivery date.
    3. On-time delivery means actual delivery date is on or before the
       estimated delivery date.
    4. Late delivery means actual delivery date is after the estimated
       delivery date.
    5. Delivery duration and delay are sourced from gold.fact_orders.
    6. Orders without sufficient valid delivery information are classified
       as not_evaluable.

===============================================================================
*/

CREATE OR ALTER VIEW gold.report_delivery AS

SELECT
    order_id,
    customer_id,
    order_status,
    order_purchase_timestamp,
    order_date,

    actual_delivery_date,
    estimated_delivery_date,

    delivery_duration_days,
    delivery_delay_days,

    CASE
        WHEN order_status <> 'delivered'
            THEN 'not_applicable'

        WHEN is_date_sequence_valid <> 1
          OR is_date_sequence_valid IS NULL
          OR actual_delivery_date IS NULL
          OR estimated_delivery_date IS NULL
            THEN 'not_evaluable'

        WHEN actual_delivery_date <= estimated_delivery_date
            THEN 'on_time'

        ELSE 'late'
    END AS delivery_status,

    CASE
        WHEN order_status = 'delivered'
         AND is_date_sequence_valid = 1
         AND actual_delivery_date IS NOT NULL
         AND estimated_delivery_date IS NOT NULL
         AND actual_delivery_date <= estimated_delivery_date
            THEN 1

        WHEN order_status = 'delivered'
         AND is_date_sequence_valid = 1
         AND actual_delivery_date IS NOT NULL
         AND estimated_delivery_date IS NOT NULL
         AND actual_delivery_date > estimated_delivery_date
            THEN 0

        ELSE NULL
    END AS is_on_time_delivery

FROM gold.fact_orders;
GO