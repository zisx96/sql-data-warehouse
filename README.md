# Olist E-Commerce Data Warehouse

An end-to-end **SQL Server data warehouse project** built using the Brazilian E-Commerce Public Dataset by Olist. The project demonstrates a layered Medallion Architecture (**Bronze → Silver → Gold**), data ingestion, data cleansing and validation, dimensional modelling, analytical views, and SQL-based data quality checks.

## Project overview

The objective is to transform the raw Olist e-commerce CSV files into a structured analytical warehouse that can support business questions across sales, customers, products, sellers, payments, delivery performance, customer satisfaction, and geography.

### Architecture

The project follows a three-layer Medallion Architecture:

- **Bronze – Raw layer:** stores source data from the Olist CSV files with minimal transformation. The layer is designed to preserve source values for traceability and reprocessing.
- **Silver – Cleansed layer:** applies data type conversions, standardization, validation, business rules, and record-level error handling. Valid records are loaded into Silver tables; rejected records are retained in corresponding rejected tables where applicable.
- **Gold – Business layer:** exposes a dimensional model and business-oriented analytical views. Gold is implemented using **views only**; no physical Gold tables or Gold ETL procedures are used.

See [`docs/architecture.drawio`](docs/architecture.drawio) for the editable architecture diagram.

## Technology stack

- Microsoft SQL Server 2025 Express
- T-SQL
- SQL Server Management Studio (SSMS)
- Git and GitHub
- draw.io / diagrams.net for the architecture diagram

## Dataset

**Brazilian E-Commerce Public Dataset by Olist**

- Dataset page: https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce
- The dataset contains multiple CSV files covering customers, orders, order items, payments, reviews, products, sellers, geolocation, and product-category translations.
- Download the dataset from Kaggle and place the CSV files in the local `datasets/olist_datasets/` directory.

The raw CSV files are intentionally not committed to this repository. See [`datasets/README.md`](datasets/README.md) for setup instructions.

## Medallion architecture and data flow

```text
Olist CSV files
      |
      v
BRONZE  (raw source tables)
      |
      |  Bronze load procedure
      v
SILVER  (cleansed and validated tables)
      | \
      |  \--> Rejected-record tables
      |
      v
GOLD    (views only)
      |
      +--> Dimension views
      +--> Fact views
      +--> Analytical report views
```

### 1. Bronze layer

**Purpose:** retain source data in a raw, auditable form before applying business transformations.

Responsibilities:
- Load source CSV data into Bronze tables.
- Keep the ingestion layer separate from business-level cleansing.
- Support reloading from source files when downstream logic changes.

Source entities:
- customers
- orders
- order_items
- order_payments
- order_reviews
- products
- sellers
- geolocation
- category_translation

### 2. Silver layer

**Purpose:** create reliable, typed, and validated datasets for downstream modelling.

Responsibilities:
- Convert source values to appropriate SQL data types.
- Standardize and cleanse values.
- Validate required fields, identifiers, dates, numeric values, and business constraints.
- Separate invalid records into rejected-record tables where applicable.
- Load Silver tables through stored procedures.
- Run Silver data-quality checks.

Silver processing is intentionally separated from Bronze ingestion so that source data remains available for auditing and reprocessing.

**Documented business rule:** the two Bronze `order_payments` records with `payment_type = 'credit_card'` and `payment_installments = 0` are retained as received in Bronze. During Silver loading, `payment_installments` is corrected to `1`. This is a Silver-layer transformation/business assumption, not a modification to the Bronze source data or a claim about the customer's original choice.

### 3. Gold layer

**Purpose:** provide business-ready data for analysis.

Gold contains **6 dimension views, 4 fact views, and 9 analytical report views**. All Gold objects are views over Silver and other Gold views; the project does not create physical Gold tables.

#### Dimension views

| View | Grain / purpose |
|---|---|
| `gold.dim_customers` | One row per `customer_id` |
| `gold.dim_products` | One row per `product_id`, including English category translation where available |
| `gold.dim_sellers` | One row per `seller_id` |
| `gold.dim_date` | One row per calendar date across the generated date range |
| `gold.dim_payment_type` | One row per distinct non-NULL payment type |
| `gold.dim_geolocation` | One row per ZIP-code prefix |

#### Fact views

| View | Grain | Main analytical use |
|---|---|---|
| `gold.fact_sales` | One row per order item (`order_id`, `order_item_id`) | Item-level sales, freight, seller and product performance, delivery measures |
| `gold.fact_orders` | One row per `order_id` | Order-level measures and pre-aggregated item, payment, and review metrics |
| `gold.fact_payments` | One row per payment transaction (`order_id`, `payment_sequential`) | Payment method, transaction value, and installments |
| `gold.fact_reviews` | One row per composite key (`review_id`, `order_id`) | Review scores, comments, and response duration |

#### Analytical report views

| View | Grain | Business purpose |
|---|---|---|
| `gold.report_sales` | One row per purchase month | Monthly sales revenue, freight, item value, orders, and items sold |
| `gold.report_customers` | One row per unique customer (`customer_unique_id`) | Customer purchase history, revenue, average order value, repeat-customer analysis |
| `gold.report_products` | One row per product | Product sales, order associations, revenue, freight, and average selling price |
| `gold.report_sellers` | One row per seller | Seller sales, order associations, freight, and revenue performance |
| `gold.report_payments` | One row per payment type | Transaction count, payment value, average payment, installments, payment mix |
| `gold.report_delivery` | One row per order | Delivery duration, delay, delivery classification, and on-time performance |
| `gold.report_reviews` | One row per review composite key | Review score distribution, sentiment grouping, and comment analysis |
| `gold.report_customers_geography` | One row per customer | Customer location with available latitude and longitude |
| `gold.report_sellers_geography` | One row per seller | Seller location with available latitude and longitude |

## Business questions supported

The Gold views support analysis in the following areas:

1. **Sales performance:** How do revenue, freight, order volume, and items sold change by month?
2. **Customer analytics:** How many unique customers and repeat customers are there? What are their purchase histories and average order values?
3. **Product analytics:** Which products and categories contribute most to item sales and revenue?
4. **Seller performance:** How do sellers compare by sales, order associations, and freight?
5. **Payment analytics:** Which payment methods are used most, and what share of payment value does each method represent?
6. **Delivery and logistics:** What proportion of evaluable delivered orders arrived on time? How long did delivery take, and how late were delayed orders?
7. **Customer satisfaction:** How are review scores distributed? What share of reviews are positive, neutral, or negative?
8. **Geographical analysis:** Where are customers and sellers located when a ZIP-prefix geolocation match is available?

## Important modelling and business rules

- **Gold is views only.** Dimensions, facts, and report outputs are defined using `CREATE OR ALTER VIEW`.
- **Fact grains are explicit.** For example, sales is item-level, payments is transaction-level, and orders is order-level.
- **Child tables are aggregated before joining to the order fact.** Items, payments, and reviews are summarized independently by `order_id` to avoid multiplying measures through many-to-many join fan-out.
- **Sales revenue and payment value are different measures.** Sales revenue is based on item `price`; payment value is sourced from payment transactions. They are not treated as interchangeable.
- **Product and seller order counts are associations.** An order can contain multiple products and/or sellers, so summed product/seller order associations can exceed the distinct order count.
- **Untranslated product categories remain available.** The Portuguese source category is retained and the English translation remains `NULL` when no translation exists.
- **Geolocation is ZIP-prefix based.** Multiple source rows can exist for a ZIP prefix. The Gold geolocation view selects the most frequently occurring state for each prefix and averages coordinates within that selected state. If state counts tie, the alphabetically earlier state is selected. No manual corrections are applied.
- **Unmatched customer/seller ZIP prefixes are preserved.** Geography report views use `LEFT JOIN`; unmatched records remain in the report with `NULL` coordinates.
- **Delivery performance uses evaluable delivered orders only.** Non-delivered orders are `not_applicable`; delivered orders with missing or invalid date information are `not_evaluable`. The on-time rate denominator is the number of evaluable delivered orders.
- **Review key is composite.** Review uniqueness is validated using (`review_id`, `order_id`), not `review_id` alone.
- **Review sentiment grouping:** scores 4–5 = positive, 3 = neutral, and 1–2 = negative.

## Repository structure

```text
sql-datawarehouse/
│
├── datasets/
│   └── README.md
│
├── scripts/
│   ├── bronze/
│   │   ├── ddl_bronze.sql
│   │   └── procedures/
│   │       └── load_bronze.sql
│   │
│   ├── silver/
│   │   ├── ddl_silver.sql
│   │   ├── procedures/
│   │   │   ├── load_customers.sql
│   │   │   ├── load_orders.sql
│   │   │   ├── load_order_items.sql
│   │   │   ├── load_order_payments.sql
│   │   │   ├── load_order_reviews.sql
│   │   │   ├── load_products.sql
│   │   │   ├── load_sellers.sql
│   │   │   ├── load_geolocation.sql
│   │   │   └── load_category_translation.sql
│   │   └── quality_checks/
│   │       └── quality_checks_silver.sql
│   │
│   └── gold/
│       ├── dimensions/
│       ├── facts/
│       └── reports/
│
├── tests/
│   ├── quality_checks_gold.sql
│   └── validation_results.md
│
├── docs/
│   ├── architecture.md
│   └── architecture.drawio
│
├── .gitignore
├── LICENSE
└── README.md
```

## Setup and execution

### Prerequisites

- SQL Server (the project was developed with SQL Server 2025 Express).
- SQL Server Management Studio (SSMS).
- The Olist CSV dataset downloaded locally.
- SQL Server access to the dataset files for `BULK INSERT` (the SQL Server service account must be able to read the folder).

### Execution order

Run the SQL scripts in this order:

1. **Database and Bronze setup**
   - Create the project database.
   - Create the Bronze schema and Bronze tables using `scripts/bronze/ddl_bronze.sql`.
   - Configure the CSV file paths in the Bronze loading script for your local machine.
   - Execute the Bronze loading procedure/script.

2. **Silver setup and loading**
   - Create Silver tables and rejected-record tables using `scripts/silver/ddl_silver.sql`.
   - Create the Silver loading stored procedures in `scripts/silver/procedures/`.
   - Execute the Silver procedures after Bronze ingestion.
   - Run `scripts/silver/quality_checks/quality_checks_silver.sql`.

3. **Gold deployment**
   - Execute Gold dimension view scripts first.
   - Execute Gold fact view scripts after their dependent dimensions/Silver tables are available.
   - Execute Gold analytical report view scripts after the required facts and dimensions exist.

4. **Gold validation**
   - Run `tests/quality_checks_gold.sql`.
   - Review the documented results in `tests/validation_results.md`.

> Update database names, file paths, and connection-specific settings to match your environment before running the scripts. Execute scripts in dependency order.

## Data quality and validation

Validation is performed at multiple stages:

- **Silver:** checks support validation of cleansed records and rejected records during loading.
- **Gold:** checks cover dimension uniqueness, fact grain uniqueness, missing identifiers, referential integrity, metric validity, source-to-target reconciliation, report-level totals, and business-rule consistency.

The Gold validation script is a read-only validation script. The report-level checks were run during development and their observed results are documented in `tests/validation_results.md`. Re-run the script after deployment in your own SQL Server environment.

Selected validated project metrics:

| Metric | Validated result |
|---|---:|
| Customers | 99,441 |
| Orders | 99,441 |
| Order items | 112,650 |
| Payment transactions | 103,886 |
| Reviews | 99,224 |
| Products | 32,951 |
| Sellers | 3,095 |
| Gold geolocation ZIP-prefix records | 19,015 |
| Unique customers in customer report | 96,096 |
| Delivered orders | 96,478 |
| Evaluable delivered orders | 96,282 |
| On-time delivered orders | 88,459 |
| On-time rate among evaluable delivered orders | 91.87% |
| Average review score | 4.09 / 5 |

These figures describe the dataset and validation results observed during project development. They are not a promise that every local deployment will produce identical results if source files or transformation scripts are changed.

## Limitations and considerations

- The source dataset is historical and does not represent live transactions.
- Geography is resolved at ZIP-prefix level, not street/address level.
- A small number of customer and seller ZIP prefixes do not match the geolocation dimension; the `LEFT JOIN` report views preserve those records with missing coordinates.
- Product category translation is incomplete in the source translation file; untranslated categories are not guessed or manually added.
- Delivery performance is calculated only for delivered orders with valid date information.
- No BI dashboard is included; the Gold views are designed to be consumed by a reporting or visualization tool.

## License

This project is licensed under the MIT License. See [`LICENSE`](LICENSE).

## Acknowledgment

The project uses the publicly available Brazilian E-Commerce Public Dataset by Olist. Dataset ownership and original terms remain with the dataset publisher.
