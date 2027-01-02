# Gold Layer Validation Results

## Project

**Project:** Olist SQL Data Warehouse  
**Database:** SQL Server  
**Architecture:** Bronze → Silver → Gold  
**Gold implementation:** SQL views only

## Gold layer objects

The Gold layer contains:

- **6 dimension views**
- **4 fact views**
- **9 analytical report views**

### Dimensions

| View | Grain |
|---|---|
| `gold.dim_customers` | One row per `customer_id` |
| `gold.dim_products` | One row per `product_id` |
| `gold.dim_sellers` | One row per `seller_id` |
| `gold.dim_date` | One row per calendar date |
| `gold.dim_payment_type` | One row per payment type |
| `gold.dim_geolocation` | One row per ZIP prefix |

### Facts

| View | Grain |
|---|---|
| `gold.fact_sales` | One row per (`order_id`, `order_item_id`) |
| `gold.fact_orders` | One row per `order_id` |
| `gold.fact_payments` | One row per (`order_id`, `payment_sequential`) |
| `gold.fact_reviews` | One row per (`review_id`, `order_id`) |

### Analytical reports

| View | Grain |
|---|---|
| `gold.report_sales` | One row per purchase month |
| `gold.report_customers` | One row per unique customer (`customer_unique_id`) |
| `gold.report_products` | One row per product |
| `gold.report_sellers` | One row per seller |
| `gold.report_payments` | One row per payment type |
| `gold.report_delivery` | One row per order |
| `gold.report_reviews` | One row per review (`review_id`, `order_id`) |
| `gold.report_customers_geography` | One row per customer |
| `gold.report_sellers_geography` | One row per seller |

---

## Validation summary

All nine analytical report views were created and individually validated during development.

| Analytical report | Validation result |
|---|---|
| `gold.report_sales` | Passed |
| `gold.report_customers` | Passed |
| `gold.report_products` | Passed |
| `gold.report_sellers` | Passed |
| `gold.report_payments` | Passed |
| `gold.report_delivery` | Passed |
| `gold.report_reviews` | Passed |
| `gold.report_customers_geography` | Passed |
| `gold.report_sellers_geography` | Passed |

## Verified results

### Core Gold facts

| Metric | Verified result |
|---|---:|
| Sales fact rows / order items | 112,650 |
| Distinct orders in sales fact | 98,666 |
| Orders fact rows | 99,441 |
| Payment transactions | 103,886 |
| Payment transaction value | 16,008,872.12 |
| Review fact rows | 99,224 |
| Sales revenue (`SUM(price)`) | 13,591,643.70 |
| Freight value | 2,251,909.54 |

### Dimension counts

| Dimension | Verified rows |
|---|---:|
| Customers | 99,441 |
| Products | 32,951 |
| Sellers | 3,095 |
| Payment types | 5 |
| Geolocation ZIP prefixes | 19,015 |
| Date dimension | 774 |

The date dimension range validated during development was **2016-09-04 to 2018-10-17**.

### Payment analytics

| Payment type | Transactions | Payment value |
|---|---:|---:|
| credit_card | 76,795 | 12,542,084.19 |
| boleto | 19,784 | 2,869,361.27 |
| voucher | 5,775 | 379,436.87 |
| debit_card | 1,529 | 217,989.79 |
| not_defined | 3 | 0.00 |
| **Total** | **103,886** | **16,008,872.12** |

The payment value contribution percentages totalled **99.99%** after rounding each payment type to two decimal places. This is an expected rounding difference.

### Delivery analytics

| Delivery KPI | Verified result |
|---|---:|
| Total orders | 99,441 |
| Delivered orders | 96,478 |
| On-time deliveries | 88,459 |
| Late deliveries | 7,823 |
| Delivered but not evaluable | 196 |
| Not applicable / non-delivered | 2,963 |
| On-time delivery rate | 91.87% |

The on-time delivery rate uses only evaluable delivered orders as its denominator:

`88,459 / (88,459 + 7,823) × 100 = 91.87%`

Canceled, unavailable, and other non-delivered orders remain in the report but are not included in the delivery-rate denominator.

### Customer satisfaction analytics

| Review KPI | Verified result |
|---|---:|
| Total reviews | 99,224 |
| Average review score | 4.09 / 5 |
| Positive reviews (4–5) | 76,470 (77.07%) |
| Neutral reviews (3) | 8,179 (8.24%) |
| Negative reviews (1–2) | 14,575 (14.69%) |
| Reviews with comments | 42,697 (43.03%) |

### Geography coverage

| Geography report | Total records | Matched | Unmatched |
|---|---:|---:|---:|
| Customer geography | 99,441 | 99,163 | 278 |
| Seller geography | 3,095 | 3,088 | 7 |

Both geography reports use `LEFT JOIN` to preserve all customer and seller records. Unmatched ZIP prefixes retain `NULL` coordinates.

---

## Important business rules and modeling decisions

1. Sales revenue is calculated from `order_items.price`; payment value is a separate measure from payment transactions.
2. Freight is tracked separately from item sales revenue.
3. Order counts use distinct `order_id`, not order-item row counts.
4. Customer-level analytics use `customer_unique_id` to identify a unique customer; `customer_id` identifies the customer record associated with an order.
5. Payment analysis preserves payment transaction grain (`order_id`, `payment_sequential`).
6. Review analysis preserves the composite key (`review_id`, `order_id`).
7. Review records are not joined directly to order-item rows for review aggregation, avoiding duplicated review counts.
8. Delivery performance is evaluated only for delivered orders with valid date sequences and both actual and estimated delivery dates.
9. Product and seller reports preserve entities with no sales through `LEFT JOIN`.
10. Geography reports preserve unmatched customers and sellers; missing coordinates are not fabricated.
11. Product categories without an English translation retain their original Portuguese category and a `NULL` English translation.
12. For conflicting geolocation states within a ZIP prefix, the most frequently occurring state is selected. Ties are resolved alphabetically. Coordinates are averaged from records belonging to the selected state.
13. Two credit-card payment records had zero installments in Bronze. The Silver transformation changes those values to one installment; Bronze remains unchanged. This is a documented business assumption, not a claim about the original customer choice.

---

## Scope limitations

The available Olist dataset does not provide sufficient information to calculate:

- True profit or product margin, because product costs and operating expenses are unavailable.
- Customer acquisition source or marketing conversion.
- Inventory levels or stock availability.
- Complete return and refund performance.
- True customer lifetime value based on profit.
- Reliable product- or seller-specific review attribution for orders involving multiple sellers or products.

These are data limitations, not missing Gold transformations.

---

## Re-running the validation

Run `quality_checks_gold.sql` after deploying the Gold views.

The script contains:
- Dimension uniqueness and missing-key checks.
- Fact grain and referential-integrity checks.
- Fact-to-Silver count and financial reconciliations.
- Analytical report reconciliation checks.
- Delivery, payment, review, and geography KPI checks.

Queries designed as exception checks should return no rows. Count and KPI queries should be compared with the verified results above.

**Note:** The results in this document record the checks and outputs observed during project development. Re-run the SQL validation script against the current database before claiming a new deployment has passed.
