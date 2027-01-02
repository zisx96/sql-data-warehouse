# Data warehouse architecture

The project uses a three-layer Medallion Architecture:

- **Bronze:** raw Olist CSV ingestion into source-aligned tables.
- **Silver:** typed, cleansed, standardized, and validated data. Invalid records are retained in rejected-record tables where applicable.
- **Gold:** business-facing dimensional and analytical views. Gold contains six dimensions, four facts, and nine report views; it does not contain physical tables or Gold ETL procedures.

## Data flow

```text
Olist CSV files
    |
    v
Bronze raw tables
    |
    v
Silver cleansing and validation procedures
    |                         |
    v                         v
Silver valid tables     Rejected-record tables
    |
    v
Gold dimension views
    |
    v
Gold fact views
    |
    v
Gold analytical report views
```

Open `architecture.drawio` in diagrams.net to view and edit the full architecture diagram.
