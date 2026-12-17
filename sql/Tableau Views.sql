/* =====================================================================
   TABLEAU VIEWS
   A view is a saved query that looks like a table. Tableau reads these
   views, not the raw tables, so the reports are simple and the Tableau
   user only needs read access to pos.analytics.
   - v_good_orders : clean orders joined with product and customer details
   - v_bad_orders  : rejected rows with the reason
   - v_load_log    : one line per pipeline run
   - v_problem_rate: how often each problem happens per run (as a %)
   - v_experiment  : the timing test results (from the Measurement sheet)
   ===================================================================== */
USE ROLE ACCOUNTADMIN;

CREATE OR REPLACE VIEW pos.analytics.v_good_orders AS
SELECT o.order_date, o.store_id, o.basket_id, o.household_key, o.product_id,
       p.department, p.brand, p.commodity_desc,
       c.age_desc, c.income_desc,
       o.quantity, o.sales_value, o.retail_disc, o.coupon_disc, o.source_file, o.loaded_at
FROM pos.core.orders o
JOIN pos.core.products  p ON p.product_id    = o.product_id
JOIN pos.core.customers c ON c.household_key = o.household_key;

CREATE OR REPLACE VIEW pos.analytics.v_bad_orders AS
SELECT DATEADD(day, day_num - 1, '2024-01-01'::DATE) AS order_date,
       store_id, basket_id, household_key, product_id, quantity, sales_value,
       error_reason, source_file, rejected_at
FROM pos.core.orders_rejected;

CREATE OR REPLACE VIEW pos.analytics.v_load_log AS
SELECT * FROM pos.ctl.load_log;

-- How often problems happen: bad rows per run and reason, as a share of rows loaded,
-- plus how long each run took
CREATE OR REPLACE VIEW pos.analytics.v_problem_rate AS
SELECT l.run_id, l.started_at,
       DATEDIFF(second, l.started_at, l.finished_at) AS run_seconds,
       l.rows_staged, l.rows_good, l.rows_bad,
       r.error_reason, COUNT(r.run_id) AS reason_rows,
       ROUND(100 * COUNT(r.run_id) / NULLIF(l.rows_staged, 0), 3) AS reason_pct
FROM pos.ctl.load_log l
LEFT JOIN pos.core.orders_rejected r ON r.run_id = l.run_id
GROUP BY 1,2,3,4,5,6,7;

-- Timing test results for the measurement chart (median of 3 runs)
CREATE OR REPLACE VIEW pos.analytics.v_experiment AS
SELECT data_set, check_mode,
       MAX(rows_in)         AS rows_in,
       MEDIAN(load_ms)      AS median_load_ms,
       MAX(bad_caught)      AS bad_caught,
       MAX(bad_let_through) AS bad_let_through
FROM pos.exp.results
GROUP BY 1, 2;

-- =====================================================================
-- TABLEAU READ-ONLY USER
-- Tableau signs in as this user. Its role can only read the views above,
-- so a report can never change or delete data. (Real password not shown.)
-- =====================================================================
CREATE ROLE IF NOT EXISTS tableau_role;
GRANT USAGE ON WAREHOUSE pos_wh            TO ROLE tableau_role;
GRANT USAGE ON DATABASE pos                TO ROLE tableau_role;
GRANT USAGE ON SCHEMA pos.analytics        TO ROLE tableau_role;
GRANT SELECT ON ALL VIEWS IN SCHEMA pos.analytics TO ROLE tableau_role;

CREATE USER IF NOT EXISTS tableau_user
  PASSWORD = '<TABLEAU_PASSWORD>'   -- Snowflake needs 14+ characters
  DEFAULT_ROLE = tableau_role
  DEFAULT_WAREHOUSE = pos_wh;
GRANT ROLE tableau_role TO USER tableau_user;
