/*
===============================================================================
    View: gold.dim_sellers
===============================================================================

    Purpose:
        Provides seller details for analytical reporting.

    Source:
        silver.sellers

    Grain:
        One row per seller_id.

    Business Key:
        seller_id

    Attributes:
        - Seller ID
        - ZIP Code Prefix
        - City
        - State

===============================================================================
*/

CREATE OR ALTER VIEW gold.dim_sellers AS

SELECT
    seller_id,
    seller_zip_code_prefix,
    seller_city,
    seller_state

FROM silver.sellers;

GO