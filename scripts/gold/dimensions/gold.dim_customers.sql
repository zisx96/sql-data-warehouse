/*
===============================================================================
    View: gold.dim_customers
===============================================================================

    Purpose:
        Provides customer information for analytical reporting.

    Source:
        silver.customers

    Grain:
        One row per customer_id.

    Business Key:
        customer_id

    Attributes:
        - Customer ID
        - Unique Customer ID
        - ZIP Code Prefix
        - City
        - State

===============================================================================
*/

CREATE OR ALTER VIEW gold.dim_customers AS

SELECT
    customer_id,
    customer_unique_id,
    customer_zip_code_prefix,
    customer_city,
    customer_state

FROM silver.customers;

GO