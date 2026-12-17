/* =====================================================================
   SETUP
   Creates the place where everything lives in Snowflake.
   - Warehouse = the compute (the engine that runs queries). XS is the
     smallest size, and it shuts itself off after 60 seconds idle to save credits.
   - Database "pos" = the whole project.
   - Schemas = folders inside the database, one for each layer of the pipeline.
   ===================================================================== */
USE ROLE ACCOUNTADMIN;

CREATE WAREHOUSE IF NOT EXISTS pos_wh
  WAREHOUSE_SIZE = XSMALL AUTO_SUSPEND = 60 AUTO_RESUME = TRUE INITIALLY_SUSPENDED = TRUE;

CREATE DATABASE IF NOT EXISTS pos;
CREATE SCHEMA IF NOT EXISTS pos.src;        -- raw data exactly as it came (dunnhumby files)
CREATE SCHEMA IF NOT EXISTS pos.stg;        -- landing area: the S3 stage and the staging table
CREATE SCHEMA IF NOT EXISTS pos.core;       -- clean tables the business uses: products, customers, orders
CREATE SCHEMA IF NOT EXISTS pos.ctl;        -- control: the loader procedure, the task, the run log
CREATE SCHEMA IF NOT EXISTS pos.analytics;  -- views that Tableau reads

USE WAREHOUSE pos_wh;
USE DATABASE pos;
