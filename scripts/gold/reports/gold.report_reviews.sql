/*
===============================================================================
Gold View: gold.report_reviews
===============================================================================

Purpose:
    Provide customer satisfaction and review analytics.

Grain:
    One row per review (review_id, order_id).

Source:
    gold.fact_reviews

Business Rules:
    1. Positive reviews have a score of 4 or 5.
    2. Neutral reviews have a score of 3.
    3. Negative reviews have a score of 1 or 2.
    4. A review is considered to have a comment if either its title
       or message is not NULL.
    5. Review percentages are calculated using total reviews.
    6. Review records are preserved at their original composite-key grain.

===============================================================================
*/

CREATE OR ALTER VIEW gold.report_reviews AS

SELECT
    review_id,
    order_id,
    review_score,

    CASE
        WHEN review_score IN (4, 5) THEN 'positive'
        WHEN review_score = 3 THEN 'neutral'
        WHEN review_score IN (1, 2) THEN 'negative'
        ELSE 'unknown'
    END AS review_category,

    CASE
        WHEN review_score IN (4, 5) THEN 1
        ELSE 0
    END AS is_positive_review,

    CASE
        WHEN review_score = 3 THEN 1
        ELSE 0
    END AS is_neutral_review,

    CASE
        WHEN review_score IN (1, 2) THEN 1
        ELSE 0
    END AS is_negative_review,

    has_comment,
    review_creation_date,
    review_answer_timestamp,
    response_duration_days

FROM gold.fact_reviews;
GO