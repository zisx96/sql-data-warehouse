# SQL Data Warehouse Project

## Project Overview

The objective is to build a modern data warehouse that consolidates data from multiple source systems (CRM and ERP), transforms raw data into clean and structured datasets, and prepares it for analytical reporting.

## Architecture

The project follows a Medallion Architecture consisting of three layers:

- **Bronze Layer:** Stores raw data ingested from source systems.
- **Silver Layer:** Cleans, standardizes, and transforms raw data.
- **Gold Layer:** Contains business-ready data for analytics and reporting.

```text
CRM & ERP Source Files
         |
         v
    Bronze Layer
      (Raw Data)
         |
         v
    Silver Layer
 (Cleaned & Transformed)
         |
         v
     Gold Layer
 (Analytics & Reporting)
```

## Tech Stack

- **Database:** Microsoft SQL Server
- **Language:** T-SQL
- **IDE:** SQL Server Management Studio (SSMS)
- **Data Sources:** CRM and ERP CSV files

## Key Features

- Data ingestion from multiple source systems.
- ETL pipeline implementation using SQL.
- Data cleaning and standardization.
- Handling missing values and duplicate records.
- Data integration across CRM and ERP systems.
- Creation of analytical views for reporting.

## Project Structure

```text
sql-data-warehouse/
│
├── datasets/
│   ├── source_crm/
│   └── source_erp/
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

## Learning Outcomes

- Understanding Data Warehouse architecture.
- Implementing SQL-based ETL pipelines.
- Working with multiple data sources.
- Data cleaning and transformation using T-SQL.
- Building a structured data warehouse for analytical purposes.
