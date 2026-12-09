\set ON_ERROR_STOP on
\pset pager off

-- Run from the repository root after sql/run_session_2.sql.

\echo '2.7 Backfill audit history: before/after loads and non-backfill days'
SELECT run_id, run_at,
       day_20260317_rows_before, day_20260317_rows,
       day_20260317_net_sales_before, day_20260317_net_sales,
       other_day_rows_before, other_day_rows_after,
       other_day_net_sales_before, other_day_net_sales_after
FROM audit.rerun_backfill_runs
ORDER BY run_id;

WITH first_two AS (
    SELECT r.*,
           row_number() OVER (ORDER BY r.run_id) AS load_number
    FROM audit.rerun_backfill_runs r
    WHERE r.day_20260317_rows_before IS NOT NULL
      AND r.day_20260317_net_sales_before IS NOT NULL
      AND r.other_day_rows_before IS NOT NULL
      AND r.other_day_net_sales_before IS NOT NULL
    ORDER BY r.run_id
    LIMIT 2
)
SELECT run_id,
       day_20260317_rows_before, day_20260317_rows,
       day_20260317_net_sales_before, day_20260317_net_sales,
       other_day_rows_before, other_day_rows_after,
       other_day_net_sales_before, other_day_net_sales_after,
       day_20260317_rows_before = day_20260317_rows AS day_rows_unchanged,
       day_20260317_net_sales_before = day_20260317_net_sales AS day_sales_unchanged,
       other_day_rows_before = other_day_rows_after
           AND other_day_net_sales_before = other_day_net_sales_after AS other_days_unchanged,
       load_number
FROM first_two
ORDER BY run_id;

WITH first_two AS (
    SELECT r.*,
           row_number() OVER (ORDER BY r.run_id) AS load_number
    FROM audit.rerun_backfill_runs r
    WHERE r.day_20260317_rows_before IS NOT NULL
      AND r.day_20260317_net_sales_before IS NOT NULL
      AND r.other_day_rows_before IS NOT NULL
      AND r.other_day_net_sales_before IS NOT NULL
    ORDER BY r.run_id
    LIMIT 2
),
first_load AS (
    SELECT * FROM first_two WHERE load_number = 1
),
second_load AS (
    SELECT * FROM first_two WHERE load_number = 2
)
SELECT first_load.day_20260317_rows_before AS day_rows_before_first_load,
       first_load.day_20260317_rows AS day_rows_after_first_load,
       second_load.day_20260317_rows AS day_rows_after_second_load,
       first_load.day_20260317_net_sales_before AS day_sales_before_first_load,
       first_load.day_20260317_net_sales AS day_sales_after_first_load,
       second_load.day_20260317_net_sales AS day_sales_after_second_load,
       second_load.day_20260317_rows_before = first_load.day_20260317_rows
           AND second_load.day_20260317_net_sales_before = first_load.day_20260317_net_sales
           AS second_load_started_at_first_load_total,
       second_load.day_20260317_rows = first_load.day_20260317_rows
           AND second_load.day_20260317_net_sales = first_load.day_20260317_net_sales
           AS second_load_did_not_change_day_total
FROM first_load
CROSS JOIN second_load;
