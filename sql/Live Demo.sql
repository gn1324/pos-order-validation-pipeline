/* =====================================================================
   LIVE DEMO  (run this in class, one query at a time with Cmd+Enter)
   Story: a store just uploaded a new day file, and it has 10 mistakes.
   We watch the pipeline catch them.
   Expected: bad 10  ->  5 unknown product, 3 unknown customer, 2 missing ID
   ===================================================================== */
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE pos_wh;

-- STEP 0: How many good and bad rows do we have right now? (say the numbers)
SELECT (SELECT COUNT(*) FROM pos.core.orders)          AS good_rows,
       (SELECT COUNT(*) FROM pos.core.orders_rejected) AS bad_rows;

-- STEP 1: Pretend to be the store: upload a day 32 file with 10 broken rows to S3
COPY INTO @pos.stg.s3_stage/orders/day=032/orders_day032.csv
FROM (
  SELECT household_key, basket_id, day_num, product_id, quantity, sales_value, store_id,
         retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc
  FROM pos.src.transactions WHERE day_num = 32
  UNION ALL
  SELECT household_key, basket_id, day_num, 91000000 + ROW_NUMBER() OVER (ORDER BY basket_id),
         quantity, sales_value, store_id, retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc
  FROM (SELECT * FROM pos.src.transactions WHERE day_num = 32 LIMIT 5)
  UNION ALL
  SELECT 81000 + ROW_NUMBER() OVER (ORDER BY basket_id), basket_id, day_num, product_id,
         quantity, sales_value, store_id, retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc
  FROM (SELECT * FROM pos.src.transactions WHERE day_num = 32 LIMIT 3)
  UNION ALL
  SELECT household_key, NULL, day_num, product_id, quantity, sales_value, store_id,
         retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc
  FROM (SELECT * FROM pos.src.transactions WHERE day_num = 32 LIMIT 2)
)
FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE)
HEADER = TRUE SINGLE = TRUE OVERWRITE = TRUE;

-- STEP 2: The new file is now sitting in the S3 orders folder
LIST @pos.stg.s3_stage/orders/ PATTERN = '.*day=032.*';

-- STEP 3: Run the pipeline (the same thing the task does every 30 minutes)
CALL pos.ctl.load_orders();          -- expect: bad 10

-- STEP 4: Why were the 10 rows rejected?
SELECT error_reason, COUNT(*) AS rows_
FROM pos.core.orders_rejected
WHERE source_file LIKE '%day=032%'
GROUP BY 1 ORDER BY 2 DESC;          -- expect 5 / 3 / 2

SELECT source_file, error_reason, product_id, household_key, basket_id
FROM pos.core.orders_rejected
WHERE source_file LIKE '%day=032%';

-- STEP 5: Run it again: the file was already loaded, so nothing loads twice
CALL pos.ctl.load_orders();          -- expect: staged 0, good 0, bad 0

-- STEP 6: Every run is written to the log
SELECT * FROM pos.ctl.load_log ORDER BY started_at DESC LIMIT 5;

-- ---------------------------------------------------------------
-- RESET (only for a practice run, so the real demo starts clean):
-- DELETE FROM pos.core.orders          WHERE source_file LIKE '%day=032%';
-- DELETE FROM pos.core.orders_rejected WHERE source_file LIKE '%day=032%';
-- REMOVE @pos.stg.s3_stage/orders/day=032/;
-- Note: COPY remembers the file name for 64 days, so after a reset the
-- same file name is skipped. For the real demo, change 032 to 033
-- everywhere in this sheet (days 33-40 all work the same way).
