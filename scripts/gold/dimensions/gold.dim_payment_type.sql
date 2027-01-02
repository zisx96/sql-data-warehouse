/*
===============================================================================
    View: gold.dim_payment_type
===============================================================================

    Purpose:
        Provides distinct payment methods for payment analytics.

    Source:
        silver.order_payments

    Grain:
        One row per payment_type.

    Business Key:
        payment_type

===============================================================================
*/

CREATE OR ALTER VIEW gold.dim_payment_type AS

SELECT DISTINCT
    payment_type

FROM silver.order_payments
WHERE payment_type IS NOT NULL;

GO