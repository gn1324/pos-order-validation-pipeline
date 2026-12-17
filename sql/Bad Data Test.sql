/* =====================================================================
   BAD DATA TEST  (day 31)
   Acts like a store sending a file with mistakes in it. The file has the
   real day 31 orders, plus 50 rows I broke on purpose:
     25 rows with a product ID that does not exist      -> UNKNOWN_PRODUCT
     15 rows with a customer ID that does not exist     -> UNKNOWN_CUSTOMER
     10 rows with no basket ID                          -> MISSING_ID
   Expected result after the pipeline runs: good 941, bad 50 (25/15/10).
   ===================================================================== */
USE ROLE ACCOUNTADMIN;
USE WAREHOUSE pos_wh;

COPY INTO @pos.stg.s3_stage/orders/day=031/orders_day031.csv
FROM (
  -- real day 31 rows (good)
  SELECT household_key, basket_id, day_num, product_id, quantity, sales_value, store_id,
         retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc
  FROM pos.src.transactions WHERE day_num = 31
  UNION ALL
  -- 25 rows with product IDs that are not in the product table
  SELECT household_key, basket_id, day_num, 90000000 + ROW_NUMBER() OVER (ORDER BY basket_id),
         quantity, sales_value, store_id, retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc
  FROM (SELECT * FROM pos.src.transactions WHERE day_num = 31 LIMIT 25)
  UNION ALL
  -- 15 rows with customer IDs that are not in the customer table
  SELECT 80000 + ROW_NUMBER() OVER (ORDER BY basket_id), basket_id, day_num, product_id,
         quantity, sales_value, store_id, retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc
  FROM (SELECT * FROM pos.src.transactions WHERE day_num = 31 LIMIT 15)
  UNION ALL
  -- 10 rows with a missing basket ID
  SELECT household_key, NULL, day_num, product_id, quantity, sales_value, store_id,
         retail_disc, trans_time, week_no, coupon_disc, coupon_match_disc
  FROM (SELECT * FROM pos.src.transactions WHERE day_num = 31 LIMIT 10)
)
FILE_FORMAT = (TYPE = CSV COMPRESSION = NONE)
HEADER = TRUE
SINGLE = TRUE
OVERWRITE = TRUE;

-- Run the pipeline now (or wait for the task):
CALL pos.ctl.load_orders();   -- expect bad 50

SELECT error_reason, COUNT(*) FROM pos.core.orders_rejected GROUP BY 1;
