/* =====================================================================
   MEASUREMENT  (the timing test that answers the research question)
   This does NOT touch the real pipeline. It uses its own schema (pos.exp)
   and its own S3 folder (exp/).
   Question: how much slower is loading when we check the data, and how
   many bad rows get through when we don't?
   - NOCHECK: COPY the files straight into an orders table. Fast, but
              nothing stops bad rows (Snowflake doesn't enforce the keys).
   - CHECKED: staging + the same checks as the Pipeline procedure.
   Two sizes: 30 days (19,490 rows) and 180 days (466,675 rows).
   About 1% of rows are broken on purpose. Each test runs 3 times and we
   keep the median, so one slow run doesn't skew the result.
   Result: checks took 1.7x (30 days) and 2.9x (180 days) as long,
   about 1 and 4 seconds extra, and caught 100% of the bad rows.
   ===================================================================== */
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE pos_wh;
ALTER SESSION SET USE_CACHED_RESULT = FALSE;

CREATE SCHEMA IF NOT EXISTS pos.exp;
REMOVE @pos.stg.s3_stage/exp/;   -- so a rerun doesn't duplicate the test files

-- 1. Test files: real orders with about 1% bad rows
--    h 0-4 -> unknown product (0.5%), h 5-7 -> unknown customer (0.3%), h 8-9 -> missing basket (0.2%)
COPY INTO @pos.stg.s3_stage/exp/d30/
FROM (SELECT IFF(h BETWEEN 5 AND 7, household_key + 80000, household_key),
             IFF(h IN (8, 9), NULL, basket_id), day_num,
             IFF(h < 5, product_id + 900000000, product_id),
             quantity, sales_value, store_id, retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc
      FROM (SELECT t.*, MOD(ABS(HASH(basket_id, product_id, trans_time)), 1000) AS h
            FROM pos.src.transactions t WHERE day_num BETWEEN 1 AND 30))
PARTITION BY ('day=' || LPAD(day_num, 3, '0'))
FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE) HEADER = TRUE;

COPY INTO @pos.stg.s3_stage/exp/d180/
FROM (SELECT IFF(h BETWEEN 5 AND 7, household_key + 80000, household_key),
             IFF(h IN (8, 9), NULL, basket_id), day_num,
             IFF(h < 5, product_id + 900000000, product_id),
             quantity, sales_value, store_id, retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc
      FROM (SELECT t.*, MOD(ABS(HASH(basket_id, product_id, trans_time)), 1000) AS h
            FROM pos.src.transactions t WHERE day_num BETWEEN 1 AND 180))
PARTITION BY ('day=' || LPAD(day_num, 3, '0'))
FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE) HEADER = TRUE;

-- 2. Test tables (copies of the pipeline tables' structure)
CREATE OR REPLACE TABLE pos.exp.orders_nocheck  LIKE pos.core.orders;
CREATE OR REPLACE TABLE pos.exp.orders_staging (
  staging_id NUMBER AUTOINCREMENT,
  household_key NUMBER, basket_id NUMBER, day_num NUMBER, product_id NUMBER,
  quantity NUMBER, sales_value NUMBER(10,2), store_id NUMBER, retail_disc NUMBER(10,2),
  trans_time STRING, week_no NUMBER, coupon_disc NUMBER(10,2), coupon_match_disc NUMBER(10,2),
  source_file STRING, loaded_at TIMESTAMP_LTZ,
  status STRING DEFAULT 'NEW', error_reason STRING, run_id STRING);
CREATE OR REPLACE TABLE pos.exp.orders          LIKE pos.core.orders;
CREATE OR REPLACE TABLE pos.exp.orders_rejected LIKE pos.core.orders_rejected;

CREATE OR REPLACE TABLE pos.exp.results (
  data_set STRING, check_mode STRING, run_no NUMBER,
  rows_in NUMBER, bad_caught NUMBER, bad_let_through NUMBER,
  load_ms NUMBER, run_at TIMESTAMP_LTZ);

-- 3. One test run: load a data set in one mode, time it, count bad rows caught and let through
CREATE OR REPLACE PROCEDURE pos.exp.run_test(data_set STRING, check_mode STRING, run_no INTEGER)
RETURNS STRING
LANGUAGE SQL
EXECUTE AS CALLER
AS
$$
DECLARE
  t0 TIMESTAMP_NTZ;
  load_ms INTEGER;
  rows_in INTEGER;
  bad_caught INTEGER DEFAULT 0;
  bad_through INTEGER;
  copy_sql STRING;
BEGIN
  IF (check_mode = 'NOCHECK') THEN
    TRUNCATE TABLE pos.exp.orders_nocheck;
    copy_sql := 'COPY INTO pos.exp.orders_nocheck (household_key, basket_id, day_num, product_id, quantity, sales_value, store_id, retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc) '
             || 'FROM (SELECT $1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12 FROM @pos.stg.s3_stage/exp/' || data_set || '/) '
             || 'FILE_FORMAT = (FORMAT_NAME = pos.stg.csv_ff) FORCE = TRUE';
    t0 := SYSDATE();
    EXECUTE IMMEDIATE :copy_sql;
    load_ms := DATEDIFF(millisecond, t0, SYSDATE());

    SELECT COUNT(*) INTO :rows_in FROM pos.exp.orders_nocheck;
    SELECT COUNT(*) INTO :bad_through
    FROM pos.exp.orders_nocheck o
    LEFT JOIN pos.core.products  p ON p.product_id    = o.product_id
    LEFT JOIN pos.core.customers c ON c.household_key = o.household_key
    WHERE o.basket_id IS NULL OR o.product_id IS NULL OR o.household_key IS NULL
       OR p.product_id IS NULL OR c.household_key IS NULL;
  ELSE
    TRUNCATE TABLE pos.exp.orders_staging;
    TRUNCATE TABLE pos.exp.orders;
    TRUNCATE TABLE pos.exp.orders_rejected;
    copy_sql := 'COPY INTO pos.exp.orders_staging (household_key, basket_id, day_num, product_id, quantity, sales_value, store_id, retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc, source_file, loaded_at) '
             || 'FROM (SELECT $1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12, METADATA$FILENAME, CURRENT_TIMESTAMP() FROM @pos.stg.s3_stage/exp/' || data_set || '/) '
             || 'FILE_FORMAT = (FORMAT_NAME = pos.stg.csv_ff) FORCE = TRUE';
    t0 := SYSDATE();
    EXECUTE IMMEDIATE :copy_sql;

    UPDATE pos.exp.orders_staging s
    SET status = IFF(v.reason IS NULL, 'GOOD', 'BAD'), error_reason = v.reason
    FROM (
      SELECT st.staging_id,
             CASE
               WHEN st.basket_id IS NULL OR st.product_id IS NULL OR st.household_key IS NULL THEN 'MISSING_ID'
               WHEN p.product_id IS NULL    THEN 'UNKNOWN_PRODUCT'
               WHEN c.household_key IS NULL THEN 'UNKNOWN_CUSTOMER'
             END AS reason
      FROM pos.exp.orders_staging st
      LEFT JOIN pos.core.products  p ON p.product_id    = st.product_id
      LEFT JOIN pos.core.customers c ON c.household_key = st.household_key) v
    WHERE s.staging_id = v.staging_id;

    INSERT INTO pos.exp.orders (household_key, basket_id, day_num, product_id, quantity, sales_value,
                                store_id, retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc, source_file, loaded_at)
    SELECT household_key, basket_id, day_num, product_id, quantity, sales_value,
           store_id, retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc, source_file, loaded_at
    FROM pos.exp.orders_staging WHERE status = 'GOOD';

    INSERT INTO pos.exp.orders_rejected
    SELECT household_key, basket_id, day_num, product_id, quantity, sales_value, store_id,
           trans_time, error_reason, source_file, CURRENT_TIMESTAMP(), NULL
    FROM pos.exp.orders_staging WHERE status = 'BAD';
    load_ms := DATEDIFF(millisecond, t0, SYSDATE());

    SELECT COUNT(*) INTO :rows_in    FROM pos.exp.orders_staging;
    SELECT COUNT(*) INTO :bad_caught FROM pos.exp.orders_rejected;
    SELECT COUNT(*) INTO :bad_through
    FROM pos.exp.orders o
    LEFT JOIN pos.core.products  p ON p.product_id    = o.product_id
    LEFT JOIN pos.core.customers c ON c.household_key = o.household_key
    WHERE o.basket_id IS NULL OR o.product_id IS NULL OR o.household_key IS NULL
       OR p.product_id IS NULL OR c.household_key IS NULL;
  END IF;

  INSERT INTO pos.exp.results
  VALUES (:data_set, :check_mode, :run_no, :rows_in, :bad_caught, :bad_through, :load_ms, CURRENT_TIMESTAMP());

  RETURN data_set || ' ' || check_mode || ' run ' || run_no || ': ' || load_ms || ' ms, rows ' || rows_in
         || ', caught ' || bad_caught || ', let through ' || bad_through;
END;
$$;

-- 4. Run each setup 3 times at each size (12 runs)
CALL pos.exp.run_test('d30',  'NOCHECK', 1);
CALL pos.exp.run_test('d30',  'CHECKED', 1);
CALL pos.exp.run_test('d30',  'NOCHECK', 2);
CALL pos.exp.run_test('d30',  'CHECKED', 2);
CALL pos.exp.run_test('d30',  'NOCHECK', 3);
CALL pos.exp.run_test('d30',  'CHECKED', 3);
CALL pos.exp.run_test('d180', 'NOCHECK', 1);
CALL pos.exp.run_test('d180', 'CHECKED', 1);
CALL pos.exp.run_test('d180', 'NOCHECK', 2);
CALL pos.exp.run_test('d180', 'CHECKED', 2);
CALL pos.exp.run_test('d180', 'NOCHECK', 3);
CALL pos.exp.run_test('d180', 'CHECKED', 3);

-- 5. Results table for the paper (median of 3 runs)
SELECT data_set, check_mode,
       MAX(rows_in)            AS rows_in,
       MEDIAN(load_ms)         AS median_load_ms,
       MAX(bad_caught)         AS bad_caught,
       MAX(bad_let_through)    AS bad_let_through,
       ROUND(100 * MAX(bad_let_through + bad_caught) / MAX(rows_in), 2) AS bad_pct_of_rows
FROM pos.exp.results
GROUP BY 1, 2
ORDER BY 1, 2;

-- 6. Clean up the test files and tables when done (optional)
-- REMOVE @pos.stg.s3_stage/exp/;
-- DROP SCHEMA pos.exp;
