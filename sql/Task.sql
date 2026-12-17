/* =====================================================================
   TASK  (the scheduler)
   A Snowflake task is like an alarm clock: every 30 minutes it calls the
   pipeline procedure, so new store files are loaded and checked without
   anyone pressing a button. SUSPEND pauses it (saves credits),
   RESUME starts it again.
   ===================================================================== */
USE ROLE ACCOUNTADMIN;

CREATE OR REPLACE TASK pos.ctl.load_orders_task
  WAREHOUSE = pos_wh
  SCHEDULE = '30 MINUTE'
AS
  CALL pos.ctl.load_orders();

ALTER TASK pos.ctl.load_orders_task RESUME;

-- History: when did it run, and did it succeed?
SELECT name, state, scheduled_time, completed_time, error_message
FROM TABLE(pos.information_schema.task_history(task_name => 'LOAD_ORDERS_TASK'))
ORDER BY scheduled_time DESC;

-- Pause it when not demoing, to save credits
-- ALTER TASK pos.ctl.load_orders_task SUSPEND;
