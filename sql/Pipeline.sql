/* =====================================================================
   PIPELINE  (the loader stored procedure: the heart of the project)
   Every time it runs it does 5 steps:
   1. LOAD     COPY new files from S3 orders/ into the staging table.
               COPY remembers which files it already loaded, so old
               files are skipped and nothing is loaded twice.
   2. CHECK    One UPDATE flags every NEW row as GOOD or BAD, using a
               LEFT JOIN to products and customers. If the join finds
               no match, the ID doesn't exist, so the row is BAD.
               All rows are checked in one query (not one by one).
   3. GOOD     GOOD rows are copied into core.orders (the clean table).
   4. BAD      BAD rows are copied into core.orders_rejected with the reason.
   5. CLEAN UP Staging is emptied for this run, and one line is written
               to the load log. Returns: "staged X, good Y, bad Z".
   ===================================================================== */
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE pos_wh;

CREATE OR REPLACE PROCEDURE pos.ctl.load_orders()
RETURNS STRING
LANGUAGE SQL
AS
$$
DECLARE
  run_id   STRING DEFAULT UUID_STRING();
  t_start  TIMESTAMP_LTZ DEFAULT CURRENT_TIMESTAMP();
  n_staged INTEGER DEFAULT 0;
  n_good   INTEGER DEFAULT 0;
  n_bad    INTEGER DEFAULT 0;
BEGIN
  -- STEP 1: LOAD new files only (COPY skips files it already loaded)
  COPY INTO pos.stg.orders_staging
    (household_key, basket_id, day_num, product_id, quantity, sales_value, store_id,
     retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc, source_file, loaded_at)
  FROM (SELECT $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12,
               METADATA$FILENAME, CURRENT_TIMESTAMP()
        FROM @pos.stg.s3_stage/orders/)
  FILE_FORMAT = (FORMAT_NAME = pos.stg.csv_ff)
  ON_ERROR = CONTINUE;

  -- STEP 2: CHECK every new row. No match in products/customers = BAD
  UPDATE pos.stg.orders_staging s
  SET status = IFF(v.reason IS NULL, 'GOOD', 'BAD'),
      error_reason = v.reason,
      run_id = :run_id
  FROM (
    SELECT st.staging_id,
           CASE
             WHEN st.basket_id IS NULL OR st.product_id IS NULL OR st.household_key IS NULL THEN 'MISSING_ID'
             WHEN p.product_id IS NULL    THEN 'UNKNOWN_PRODUCT'
             WHEN c.household_key IS NULL THEN 'UNKNOWN_CUSTOMER'
           END AS reason
    FROM pos.stg.orders_staging st
    LEFT JOIN pos.core.products  p ON p.product_id    = st.product_id
    LEFT JOIN pos.core.customers c ON c.household_key = st.household_key
    WHERE st.status = 'NEW') v
  WHERE s.staging_id = v.staging_id;
  n_staged := SQLROWCOUNT;

  -- STEP 3: GOOD rows go to the clean orders table (dataset day 1 = 2024-01-01)
  INSERT INTO pos.core.orders
    (household_key, basket_id, order_date, day_num, product_id, quantity, sales_value, store_id,
     retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc, source_file, loaded_at, run_id)
  SELECT household_key, basket_id, DATEADD(day, day_num - 1, '2024-01-01'::DATE), day_num,
         product_id, quantity, sales_value, store_id, retail_disc, trans_time, week_no,
         coupon_disc, coupon_match_disc, source_file, loaded_at, run_id
  FROM pos.stg.orders_staging
  WHERE status = 'GOOD' AND run_id = :run_id;
  n_good := SQLROWCOUNT;

  -- STEP 4: BAD rows go to orders_rejected, with the reason
  INSERT INTO pos.core.orders_rejected
  SELECT household_key, basket_id, day_num, product_id, quantity, sales_value, store_id,
         trans_time, error_reason, source_file, CURRENT_TIMESTAMP(), run_id
  FROM pos.stg.orders_staging
  WHERE status = 'BAD' AND run_id = :run_id;
  n_bad := SQLROWCOUNT;

  -- STEP 5: CLEAN UP staging and write one line to the run log
  DELETE FROM pos.stg.orders_staging WHERE run_id = :run_id;

  INSERT INTO pos.ctl.load_log
  VALUES (:run_id, :t_start, CURRENT_TIMESTAMP(), :n_staged, :n_good, :n_bad);

  RETURN 'staged ' || n_staged || ', good ' || n_good || ', bad ' || n_bad;
END;
$$;

-- Run it by hand (the task below does this every 30 minutes)
CALL pos.ctl.load_orders();
SELECT * FROM pos.ctl.load_log ORDER BY started_at DESC;

-- Run it again: no new files, so it reports "staged 0". Nothing loads twice.
CALL pos.ctl.load_orders();
