/*
===============================================================================
Gold Dimension: gold.dim_geolocation
===============================================================================

Purpose:
    Provide ZIP-level geographic information for customer and seller analysis.

Source:
    silver.geolocation

Grain:
    One row per ZIP code prefix.

Transformations:
    1. Aggregate records by ZIP prefix and state.
    2. Select the most frequently occurring state per ZIP prefix.
    3. Calculate average latitude and longitude using the selected state.
    4. Retain source record counts and state conflict information.
    5. Exclude city because multiple city names exist for some ZIP prefixes.

Business Rule:
    The most frequently occurring state is selected as the representative
    state. Ties are resolved alphabetically by state code.

===============================================================================
*/

CREATE OR ALTER VIEW gold.dim_geolocation AS

WITH StateSummary AS
(
    SELECT
        zip_code_prefix,
        state,
        COUNT(*) AS state_record_count,
        AVG(latitude) AS latitude,
        AVG(longitude) AS longitude
    FROM silver.geolocation
    GROUP BY
        zip_code_prefix,
        state
),

RankedStates AS
(
    SELECT
        zip_code_prefix,
        state,
        state_record_count,
        latitude,
        longitude,

        SUM(state_record_count) OVER
        (
            PARTITION BY zip_code_prefix
        ) AS source_record_count,

        COUNT(*) OVER
        (
            PARTITION BY zip_code_prefix
        ) AS distinct_state_count,

        ROW_NUMBER() OVER
        (
            PARTITION BY zip_code_prefix
            ORDER BY
                state_record_count DESC,
                state ASC
        ) AS state_rank

    FROM StateSummary
)

SELECT
    zip_code_prefix,
    state,
    latitude,
    longitude,
    source_record_count,
    state_record_count,
    distinct_state_count

FROM RankedStates
WHERE state_rank = 1;
GO