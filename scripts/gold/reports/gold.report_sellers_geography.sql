/*
===============================================================================
Gold View: gold.report_sellers_geography
===============================================================================

Purpose:
    Enrich seller location details with geographic coordinates.

Grain:
    One row per seller_id.

Sources:
    gold.dim_sellers
    gold.dim_geolocation

Business Rules:
    1. Preserve every seller using LEFT JOIN.
    2. Match seller ZIP prefix with geolocation ZIP prefix.
    3. Unmatched ZIP prefixes retain NULL latitude and longitude.
    4. Seller city and state remain sourced from the seller dimension.
    5. No geolocation state or diagnostic count columns are included.

===============================================================================
*/

CREATE OR ALTER VIEW gold.report_sellers_geography AS

SELECT
    s.seller_id,
    s.seller_zip_code_prefix,
    s.seller_city,
    s.seller_state,
    g.latitude,
    g.longitude

FROM gold.dim_sellers AS s

LEFT JOIN gold.dim_geolocation AS g
    ON s.seller_zip_code_prefix = g.zip_code_prefix;
GO