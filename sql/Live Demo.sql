/* =====================================================================
   LIVE DEMO  -  a store's next-day file arrives with 10 mistakes
   ---------------------------------------------------------------------
   HOW TO RUN:  do NOT use "Run All".
   For each step: click anywhere inside that step's query, press
   Cmd+Enter, look at the result, then move to the next step.

   Expected at the end: bad 10 -> 5 unknown product, 3 unknown customer,
   2 missing ID. Nothing reaches the orders table.

   Already practiced with day 032? Change 032 to 033 everywhere below
   (Cmd+F / replace). Days 033-040 all work the same way.
   ===================================================================== */


/* =====================================================================
   SETUP (run once when you open the sheet)
   ===================================================================== */
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE pos_wh;


/* =====================================================================
   STEP 1 of 10  -  Pause the 30-minute task
   Why: so the task doesn't load the new file before you do.
   Expect: "Statement executed successfully."
   ===================================================================== */
ALTER TASK pos.ctl.load_orders_task SUSPEND;


/* =====================================================================
   STEP 2 of 10  -  How many good and bad rows do we have right now?
   Say the two numbers out loud so the class sees them change later.
   Expect: one row with good_rows and bad_rows.
   ===================================================================== */
SELECT (SELECT COUNT(*) FROM pos.core.orders)          AS good_rows,
       (SELECT COUNT(*) FROM pos.core.orders_rejected) AS bad_rows;


/* =====================================================================
   STEP 3 of 10  -  Act as the store: upload a day 32 file to S3
   It holds the real day 32 orders plus 10 broken rows:
     5 with a product ID that doesn't exist
     3 with a customer that doesn't exist
     2 with no basket ID
   Expect: one row showing rows_unloaded (the file was written).
   ===================================================================== */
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


/* =====================================================================
   STEP 4 of 10  -  Show the new file sitting in the S3 orders folder
   Expect: one file, orders/day=032/orders_day032.csv
   ===================================================================== */
LIST @pos.stg.s3_stage/orders/ PATTERN = '.*day=032.*';


/* =====================================================================
   STEP 5 of 10  -  Run the pipeline (what the task does every 30 min)
   Expect: "staged X, good X-10, bad 10"
   ===================================================================== */
CALL pos.ctl.load_orders();


/* =====================================================================
   STEP 6 of 10  -  Where did the day 32 rows go?
   The one file was split in two: most rows to orders, 10 to rejected.
   Expect: orders = the good count from step 5, orders_rejected = 10
   ===================================================================== */
SELECT 'orders (GOOD)' AS destination, COUNT(*) AS rows_
FROM pos.core.orders WHERE source_file LIKE '%day=032%'
UNION ALL
SELECT 'orders_rejected (BAD)', COUNT(*)
FROM pos.core.orders_rejected WHERE source_file LIKE '%day=032%';


/* =====================================================================
   STEP 7 of 10  -  Why were the 10 rows rejected?
   Expect: UNKNOWN_PRODUCT 5, UNKNOWN_CUSTOMER 3, MISSING_ID 2
   ===================================================================== */
SELECT error_reason, COUNT(*) AS rows_
FROM pos.core.orders_rejected
WHERE source_file LIKE '%day=032%'
GROUP BY 1 ORDER BY 2 DESC;


/* =====================================================================
   STEP 8 of 10  -  Proof the orders table is clean
   Look for any day 32 row in orders whose product or customer
   doesn't exist, or that has a missing ID.
   Expect: 0
   ===================================================================== */
SELECT COUNT(*) AS bad_rows_in_orders
FROM pos.core.orders o
LEFT JOIN pos.core.products  p ON p.product_id    = o.product_id
LEFT JOIN pos.core.customers c ON c.household_key = o.household_key
WHERE o.source_file LIKE '%day=032%'
  AND (p.product_id IS NULL OR c.household_key IS NULL OR o.basket_id IS NULL);


/* =====================================================================
   STEP 9 of 10  -  Run the pipeline again
   The file was already loaded, so nothing loads twice.
   Expect: "staged 0, good 0, bad 0"
   ===================================================================== */
CALL pos.ctl.load_orders();


/* =====================================================================
   STEP 10 of 10  -  Every run is written to the load log
   Expect: the two runs you just did at the top
   ===================================================================== */
SELECT * FROM pos.ctl.load_log ORDER BY started_at DESC LIMIT 5;


/* =====================================================================
   OPTIONAL  -  show the 10 bad rows themselves
   ===================================================================== */
SELECT source_file, error_reason, product_id, household_key, basket_id
FROM pos.core.orders_rejected
WHERE source_file LIKE '%day=032%';


/* #####################################################################
   ####                                                             ####
   ####   RESET  -  DO NOT RUN DURING THE DEMO                      ####
   ####   Only after a PRACTICE run, to clean up.                   ####
   ####   Remove the "--" in front of a line to run it.             ####
   ####                                                             ####
   #####################################################################
   Snowflake remembers file names for 64 days, so after a reset the same
   name is skipped: change 032 to 033 everywhere for the real demo. */
-- DELETE FROM pos.core.orders          WHERE source_file LIKE '%day=032%';
-- DELETE FROM pos.core.orders_rejected WHERE source_file LIKE '%day=032%';
-- REMOVE @pos.stg.s3_stage/orders/day=032/;
