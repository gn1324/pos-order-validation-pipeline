/* =====================================================================
   LOAD SOURCE DATA
   1. Copy the 3 dunnhumby CSV files from S3 into raw tables (pos.src).
   2. Build the two master tables the checks compare against:
      products and customers.
   3. Pretend to be the stores: write one orders file per day (days 1-30)
      into the S3 orders/ folder. From here on, the pipeline only ever
      reads that orders/ folder, like it would in a real company.
   ===================================================================== */
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE pos_wh;

-- 1. Raw tables (columns in the same order as the CSV files)
CREATE OR REPLACE TABLE pos.src.transactions (
  household_key NUMBER, basket_id NUMBER, day_num NUMBER, product_id NUMBER,
  quantity NUMBER, sales_value NUMBER(10,2), store_id NUMBER, retail_disc NUMBER(10,2),
  trans_time STRING, week_no NUMBER, coupon_disc NUMBER(10,2), coupon_match_disc NUMBER(10,2));

CREATE OR REPLACE TABLE pos.src.product (
  product_id NUMBER, manufacturer NUMBER, department STRING, brand STRING,
  commodity_desc STRING, sub_commodity_desc STRING, curr_size_of_product STRING);

CREATE OR REPLACE TABLE pos.src.hh_demographic (
  age_desc STRING, marital_status_code STRING, income_desc STRING, homeowner_desc STRING,
  hh_comp_desc STRING, household_size_desc STRING, kid_category_desc STRING, household_key NUMBER);

-- COPY INTO = bulk load files from S3 into a table
COPY INTO pos.src.transactions   FROM @pos.stg.s3_stage/source/transaction_data.csv;
COPY INTO pos.src.product        FROM @pos.stg.s3_stage/source/product.csv;
COPY INTO pos.src.hh_demographic FROM @pos.stg.s3_stage/source/hh_demographic.csv;

-- Check the counts: about 2.6 million transactions, 92,353 products, 2,500 households
SELECT (SELECT COUNT(*) FROM pos.src.transactions)  AS transactions,
       (SELECT COUNT(*) FROM pos.src.product)       AS products,
       (SELECT COUNT(DISTINCT household_key) FROM pos.src.transactions) AS households;

-- 2. Master tables. PRIMARY KEY is written here, but Snowflake does NOT enforce it.
--    That is the whole problem this project is about.
CREATE OR REPLACE TABLE pos.core.products (
  product_id NUMBER PRIMARY KEY, manufacturer NUMBER, department STRING, brand STRING,
  commodity_desc STRING, sub_commodity_desc STRING, curr_size_of_product STRING);
INSERT INTO pos.core.products SELECT * FROM pos.src.product;

-- Customers = every household that shopped, with age/income where the data has it
CREATE OR REPLACE TABLE pos.core.customers (
  household_key NUMBER PRIMARY KEY, age_desc STRING, income_desc STRING,
  homeowner_desc STRING, household_size_desc STRING, kid_category_desc STRING);
INSERT INTO pos.core.customers
SELECT t.household_key, d.age_desc, d.income_desc, d.homeowner_desc,
       d.household_size_desc, d.kid_category_desc
FROM (SELECT DISTINCT household_key FROM pos.src.transactions) t
LEFT JOIN pos.src.hh_demographic d ON d.household_key = t.household_key;

-- 3. Act as the stores' POS system: one CSV per day into s3://.../orders/day=001/ ... day=030/
--    REMOVE first, so running this twice doesn't create a second copy of every file
--    (this happened to me once and doubled the orders).
REMOVE @pos.stg.s3_stage/orders/;
COPY INTO @pos.stg.s3_stage/orders/
FROM (SELECT household_key, basket_id, day_num, product_id, quantity, sales_value, store_id,
             retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc
      FROM pos.src.transactions WHERE day_num BETWEEN 1 AND 30)
PARTITION BY ('day=' || LPAD(day_num, 3, '0'))
FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE)
HEADER = TRUE;

LIST @pos.stg.s3_stage/orders/;   -- 30 day files
