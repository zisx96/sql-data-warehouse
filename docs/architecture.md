# Data warehouse architecture


<img width="5466" height="2781" alt="architecture" src="https://github.com/user-attachments/assets/dd0abbbf-65cc-4461-891e-a71964243d6a" />


## The project uses a three-layer Medallion Architecture:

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


