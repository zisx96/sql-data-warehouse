# Olist E-Commerce Data Warehouse

## Project Overview

An end-to-end SQL Data Warehouse project built using Microsoft SQL Server and T-SQL. This project uses the Brazilian E-Commerce Public Dataset by Olist to integrate and transform e-commerce data into a centralized analytical repository.

The warehouse processes data related to customers, orders, products, sellers, payments, and reviews through structured ETL workflows, making it suitable for business intelligence and analytical reporting.

## Business Problem

E-commerce businesses generate large volumes of data across multiple operational areas, including customer activity, product sales, order management, and payments.

Analyzing this data independently makes it difficult to obtain a unified view of business performance.

This project addresses these challenges by building a centralized data warehouse that integrates different datasets and provides consistent, analytics-ready information.

## Project Objectives

- Integrate multiple e-commerce datasets into a centralized warehouse.
- Develop SQL-based ETL pipelines for data ingestion and transformation.
- Clean and standardize inconsistent source data.
- Handle missing values, duplicates, and data quality issues.
- Establish relationships between customers, orders, products, and sellers.
- Prepare business-ready datasets for analytical reporting.
- Enable analysis of sales performance, customer behavior, and product trends.

## Data Architecture

The project follows a Medallion Architecture consisting of three layers:

### 1. Bronze Layer – Raw Data

- Loads raw CSV files into SQL Server.
- Preserves source data with minimal transformation.
- Maintains separate tables for each source dataset.
- Provides the foundation for downstream processing.

### 2. Silver Layer – Cleaned Data

- Handles missing and duplicate records.
- Standardizes data types and inconsistent values.
- Validates relationships between datasets.
- Performs data cleaning and transformation.
- Integrates related e-commerce datasets.

### 3. Gold Layer – Business-Ready Data

- Organizes transformed data for analytical consumption.
- Creates customer, product, seller, and sales-oriented datasets.
- Provides analytical views for reporting.
- Supports business intelligence and decision-making.

## Data Sources

The project uses the Brazilian E-Commerce Public Dataset by Olist.

| Dataset | Description |
|---|---|
| Customers | Customer identifiers and location details |
| Orders | Order status and timestamps |
| Order Items | Products associated with each order |
| Products | Product attributes and categories |
| Sellers | Seller information |
| Payments | Payment methods and transaction amounts |
| Reviews | Customer ratings and feedback |
| Geolocation | Geographic coordinates and postal codes |
| Category Translation | Portuguese-to-English product category translations |

## ETL Workflow

### Extract
- Ingests source CSV files into the Bronze layer.
- Loads datasets into SQL Server staging tables.
- Maintains source-level separation.

### Transform
- Cleans and validates incoming records.
- Handles missing and inconsistent values.
- Standardizes dates and data types.
- Integrates related datasets using appropriate keys.
- Performs data quality checks.

### Load
- Loads transformed data into the Silver layer.
- Organizes business-ready datasets in the Gold layer.
- Makes analytical data available for reporting and querying.

## Technology Stack

| Technology | Purpose |
|---|---|
| Microsoft SQL Server | Data Warehouse |
| T-SQL | ETL and data transformation |
| SQL Server Management Studio | Database development |
| CSV | Source data format |

## Repository Structure

```text
olist-data-warehouse/
│
├── datasets/
│   └── raw/
│       ├── customers.csv
│       ├── orders.csv
│       ├── order_items.csv
│       ├── products.csv
│       ├── sellers.csv
│       ├── payments.csv
│       ├── reviews.csv
│       ├── geolocation.csv
│       └── category_translation.csv
│
├── scripts/
│   ├── bronze/
│   ├── silver/
│   └── gold/
│
├── docs/
│
└── README.md
```

## Business Analysis

The Gold layer is designed to support analytical queries such as:

- What are the total sales and order trends over time?
- Which product categories generate the highest revenue?
- Which sellers contribute the most to sales?
- What are the most common payment methods?
- How do customer purchase patterns vary across locations?
- What is the relationship between delivery performance and customer reviews?

## Skills Demonstrated

- SQL Server and T-SQL
- Data Warehouse Development
- ETL Pipeline Development
- Data Integration
- Data Cleaning and Transformation
- Data Quality Management
- Relational Data Modelling
- Analytical SQL Queries

## Dataset Source

**Brazilian E-Commerce Public Dataset by Olist**

https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce

The dataset is provided under the CC BY-NC-SA 4.0 license.

## License

The source code in this repository is licensed under the MIT License.

The third-party Olist dataset remains subject to its original CC BY-NC-SA 4.0 license. The MIT License does not apply to the dataset.
