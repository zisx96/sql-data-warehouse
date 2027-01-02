
/*
===============================================================================
    View: gold.fact_payments
===============================================================================

    Purpose:
        Provides payment transaction-level information for analytical
        reporting.

    Source:
        silver.order_payments

    Grain:
        One row per payment transaction
        (order_id, payment_sequential).

    Business Key:
        order_id + payment_sequential

    Measures:
        - Payment value
        - Payment installments
        - Payment sequence validity

===============================================================================
*/

CREATE OR ALTER VIEW gold.fact_payments AS

SELECT
    -- Transaction identifiers
    order_id,
    payment_sequential,

    -- Dimension attribute
    payment_type,

    -- Payment measures
    payment_value,
    payment_installments,

    -- Data quality indicator
    is_payment_sequence_valid

FROM silver.order_payments;

GO
