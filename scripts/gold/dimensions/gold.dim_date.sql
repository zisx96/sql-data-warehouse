/*
===============================================================================
    View: gold.dim_date
===============================================================================

    Purpose:
        Provides calendar attributes for analytical reporting.

    Source:
        silver.orders

    Grain:
        One row per calendar date.

    Date Range:
        Minimum to maximum order purchase date.

===============================================================================
*/

CREATE OR ALTER VIEW gold.dim_date AS

WITH DateRange AS
(
    SELECT
        MIN(CAST(order_purchase_timestamp AS DATE)) AS min_date,
        MAX(CAST(order_purchase_timestamp AS DATE)) AS max_date
    FROM silver.orders
    WHERE order_purchase_timestamp IS NOT NULL
),
Numbers AS
(
    SELECT TOP
    (
        SELECT DATEDIFF(DAY, min_date, max_date) + 1
        FROM DateRange
    )
        ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS n
    FROM sys.all_objects a
    CROSS JOIN sys.all_objects b
),
Calendar AS
(
    SELECT
        DATEADD(DAY, n.n, dr.min_date) AS full_date
    FROM Numbers n
    CROSS JOIN DateRange dr
)

SELECT
    full_date,
    YEAR(full_date) AS year,
    DATEPART(QUARTER, full_date) AS quarter,
    MONTH(full_date) AS month_number,
    DATENAME(MONTH, full_date) AS month_name,
    CONVERT(CHAR(7), full_date, 120) AS year_month,
    DAY(full_date) AS day_of_month,
    DATEPART(ISO_WEEK, full_date) AS iso_week_number,

    -- Monday = 1, Sunday = 7
    (DATEDIFF(DAY, '19000101', full_date) % 7) + 1 AS day_of_week,

    DATENAME(WEEKDAY, full_date) AS day_name,

    CASE
        WHEN DATEDIFF(DAY, '19000101', full_date) % 7 IN (5, 6)
            THEN 1
        ELSE 0
    END AS is_weekend

FROM Calendar;

GO