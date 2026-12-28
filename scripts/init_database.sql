/*
=========================================================
Database Initialization Script
=========================================================

Project     : SQL Data Warehouse
Database    : DataWarehouse
Purpose     : Initialize the Data Warehouse environment
              by creating the database and its schemas.

Schemas:
    1. bronze - Stores raw data from source systems.
    2. silver - Stores cleaned and transformed data.
    3. gold   - Stores business-ready analytical data.

WARNING:
    This script drops the existing DataWarehouse database
    if it already exists. All existing data will be lost.

=========================================================
*/

USE master;
GO

-- Check if the DataWarehouse database already exists
IF EXISTS (SELECT 1 FROM sys.databases WHERE name = 'DataWarehouse')
BEGIN
    -- Set database to SINGLE_USER to terminate active connections
    ALTER DATABASE DataWarehouse
    SET SINGLE_USER WITH ROLLBACK IMMEDIATE;

    -- Drop the existing database
    DROP DATABASE DataWarehouse;
END;
GO

-- Create a fresh DataWarehouse database
CREATE DATABASE DataWarehouse;
GO

-- Create Bronze schema for storing raw source data
CREATE SCHEMA bronze;
GO

-- Create Silver schema for cleaned and transformed data
CREATE SCHEMA silver;
GO

-- Create Gold schema for business-ready analytical data
CREATE SCHEMA gold;
GO
