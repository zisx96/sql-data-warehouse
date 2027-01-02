/*
===============================================================================
    View: gold.dim_products
===============================================================================

    Purpose:
        Provides product details and translated product categories
        for analytical reporting.

    Sources:
        silver.products
        silver.category_translation

    Grain:
        One row per product_id.

    Business Key:
        product_id

    Transformation:
        - Enriches products with English category names.
        - Retains the original Portuguese category name.
        - Uses LEFT JOIN to retain products without a category translation.

===============================================================================
*/

CREATE OR ALTER VIEW gold.dim_products AS

SELECT
    p.product_id,
    p.product_category_name,
    ct.product_category_name_english,
    p.product_name_lenght,
    p.product_description_lenght,
    p.product_photos_qty,
    p.product_weight_g,
    p.product_length_cm,
    p.product_height_cm,
    p.product_width_cm

FROM silver.products p
LEFT JOIN silver.category_translation ct
    ON p.product_category_name = ct.product_category_name;

GO