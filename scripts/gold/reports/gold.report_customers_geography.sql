
/*
===============================================================================
Gold Report: Customer Geography
===============================================================================

Object:
    View: gold.report_customers_geography

Purpose:
    Enrich customer information with geographic coordinates to support
    regional customer analysis and geographic segmentation.

Source Tables:
    gold.dim_customers
    gold.dim_geolocation

Target:
    gold.report_customers_geography

Grain:
    One row per customer_id.

Business Rules:
    1. Customer ZIP code prefix is used to identify geographic coordinates.
    2. Geolocation data is joined using a LEFT JOIN to preserve all customers.
    3. Customers without a matching ZIP prefix are retained with NULL
       latitude and longitude.
    4. Customer city and state are taken from the customer dimension.
    5. Latitude and longitude represent average coordinates for the
       selected ZIP prefix and its most frequently occurring state.
    6. No additional cleansing or deduplication is performed in Gold.

===============================================================================
*/

CREATE OR ALTER VIEW gold.report_customers_geography AS

SELECT
    -- Customer Identifiers
    c.customer_id,
    c.customer_unique_id,

    -- Customer Location
    c.customer_zip_code_prefix,
    c.customer_city,
    c.customer_state,

    -- Geographic Coordinates
    g.latitude,
    g.longitude

FROM gold.dim_customers AS c

LEFT JOIN gold.dim_geolocation AS g
    ON c.customer_zip_code_prefix = g.zip_code_prefix;

GO
