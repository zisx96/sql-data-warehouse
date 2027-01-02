
/*
===============================================================================
    View: gold.fact_reviews
===============================================================================

    Purpose:
        Provides review-level information for customer satisfaction
        analytics.

    Source:
        silver.order_reviews

    Grain:
        One row per review_id + order_id.

    Business Key:
        review_id + order_id

    Measures:
        - Review score
        - Comment availability
        - Response duration

===============================================================================
*/

CREATE OR ALTER VIEW gold.fact_reviews AS

SELECT
    -- Review identifiers
    review_id,
    order_id,

    -- Review measure
    review_score,

    -- Review comments
    review_comment_title,
    review_comment_message,

    CASE
        WHEN review_comment_title IS NOT NULL
          OR review_comment_message IS NOT NULL
        THEN 1
        ELSE 0
    END AS has_comment,

    -- Review dates
    review_creation_date,
    review_answer_timestamp,

    -- Response duration in days
    CASE
        WHEN review_creation_date IS NOT NULL
         AND review_answer_timestamp IS NOT NULL
         AND review_answer_timestamp >= review_creation_date
        THEN CAST(
            DATEDIFF_BIG(
                MINUTE,
                review_creation_date,
                review_answer_timestamp
            ) / 1440.0 AS DECIMAL(10,2)
        )
        ELSE NULL
    END AS response_duration_days

FROM silver.order_reviews;

GO
