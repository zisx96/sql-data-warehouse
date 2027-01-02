
/*
===============================================================================
Gold Report: Payment Analytics
===============================================================================

Object:
    View: gold.report_payments

Purpose:
    Analyze payment transaction volume, payment value, and payment
    method contribution.

Source:
    gold.fact_payments
    gold.dim_payment_type

Target:
    gold.report_payments

Grain:
    One row per payment_type.

Business KPIs:
    1. Total Payment Transactions
    2. Total Payment Value
    3. Average Payment Value
    4. Total Installments
    5. Average Installments
    6. Payment Value Contribution Percentage

Business Rules:
    1. Payment metrics are calculated at payment transaction grain.
    2. Each payment transaction is counted separately.
    3. Payment value is not treated as sales revenue.
    4. Average payment value is calculated per transaction.
    5. Average installments exclude NULL values.
    6. All payment types are retained, including not_defined.
    7. Payment contribution is calculated against total payment value.

===============================================================================
*/

CREATE OR ALTER VIEW gold.report_payments AS

WITH PaymentSummary AS
(
    SELECT
        payment_type,

        COUNT(*) AS total_payment_transactions,

        SUM(payment_value) AS total_payment_value,

        AVG(payment_value) AS average_payment_value,

        SUM(payment_installments) AS total_installments,

        AVG(CAST(payment_installments AS DECIMAL(18,2)))
            AS average_installments

    FROM gold.fact_payments
    GROUP BY payment_type
)

SELECT
    -- Payment Method
    payment_type,

    -- Transaction Metrics
    total_payment_transactions,

    -- Payment Value Metrics
    total_payment_value,
    CAST(average_payment_value AS DECIMAL(18,2))
        AS average_payment_value,

    -- Installment Metrics
    total_installments,
    CAST(average_installments AS DECIMAL(10,2))
        AS average_installments,

    -- Payment Value Contribution
    CAST(
        total_payment_value * 100.0
        / NULLIF(SUM(total_payment_value) OVER (), 0)
        AS DECIMAL(10,2)
    ) AS payment_value_percentage

FROM PaymentSummary;
GO
