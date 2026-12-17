/* =====================================================================
   CREATING TABLES  (the 4 tables the pipeline uses)
   - orders_staging : every new row lands here first, good or bad.
                      status starts as NEW and becomes GOOD or BAD.
   - orders         : the clean table that reports use. GOOD rows only.
   - orders_rejected: BAD rows, with the reason, kept so someone can fix
                      or delete them later.
   - load_log       : one line per pipeline run (how many rows, good, bad).
   ===================================================================== */
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE pos_wh;

CREATE OR REPLACE TABLE pos.stg.orders_staging (
  staging_id NUMBER AUTOINCREMENT,
  household_key NUMBER, basket_id NUMBER, day_num NUMBER, product_id NUMBER,
  quantity NUMBER, sales_value NUMBER(10,2), store_id NUMBER, retail_disc NUMBER(10,2),
  trans_time STRING, week_no NUMBER, coupon_disc NUMBER(10,2), coupon_match_disc NUMBER(10,2),
  source_file STRING,              -- which S3 file the row came from
  loaded_at TIMESTAMP_LTZ,
  status STRING DEFAULT 'NEW',     -- NEW -> GOOD or BAD
  error_reason STRING,             -- why it is BAD
  run_id STRING);                  -- which pipeline run handled it

-- The FOREIGN KEYs (REFERENCES) are declared but NOT enforced by Snowflake
CREATE OR REPLACE TABLE pos.core.orders (
  order_line_id NUMBER AUTOINCREMENT PRIMARY KEY,
  household_key NUMBER REFERENCES pos.core.customers(household_key),
  basket_id NUMBER, order_date DATE, day_num NUMBER,
  product_id NUMBER REFERENCES pos.core.products(product_id),
  quantity NUMBER, sales_value NUMBER(10,2), store_id NUMBER, retail_disc NUMBER(10,2),
  trans_time STRING, week_no NUMBER, coupon_disc NUMBER(10,2), coupon_match_disc NUMBER(10,2),
  source_file STRING, loaded_at TIMESTAMP_LTZ, run_id STRING);

CREATE OR REPLACE TABLE pos.core.orders_rejected (
  household_key NUMBER, basket_id NUMBER, day_num NUMBER, product_id NUMBER,
  quantity NUMBER, sales_value NUMBER(10,2), store_id NUMBER, trans_time STRING,
  error_reason STRING, source_file STRING, rejected_at TIMESTAMP_LTZ, run_id STRING);

CREATE OR REPLACE TABLE pos.ctl.load_log (
  run_id STRING, started_at TIMESTAMP_LTZ, finished_at TIMESTAMP_LTZ,
  rows_staged NUMBER, rows_good NUMBER, rows_bad NUMBER);

-- Proof that Snowflake does not enforce the foreign key:
-- product 999999999 does not exist, but this insert works with no error.
-- (Run it, show it, then delete it.)
-- INSERT INTO pos.core.orders (household_key, basket_id, product_id, quantity, sales_value)
-- VALUES (1, 1, 999999999, 1, 1.00);
-- DELETE FROM pos.core.orders WHERE product_id = 999999999;
