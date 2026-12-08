-- SESSION 2, evidence 2.12: one business question's plan before and after a summary table.
-- Lead: Performance Tuner.
--
-- Question: Q1, net sales per branch type, per branch and per term, with ROLLUP subtotals.
-- Q1 adds up every row of the fact, so an index cannot help it: the planner still reads the whole
-- table. A summary table can. mart.mv_daily_branch_net_sales holds one row per branch per day,
-- built from the governed metric mart.v_net_sales, so net sales is still defined in one place.
--
-- Run it after sql/03_marts/04_metric_net_sales.sql and sql/06_analytics/business_questions.sql:
--   psql -d campus_store -f sql/06_analytics/02_q1_summary_table_plan.sql
-- Run it 3 times and read the 3rd run (the first run warms the cache).
-- Safe to run again: it creates the summary only if it is missing, then refreshes it.
--
-- After every later load, refresh the summary (runbook section 2):
--   psql -d campus_store -c "REFRESH MATERIALIZED VIEW mart.mv_daily_branch_net_sales;"
-- Row-level security does not apply to a materialized view, so it is never granted to the
-- branch manager roles (sql/07_security/01_row_level_security.sql).

\set ON_ERROR_STOP on
\pset pager off

-- The same settings as the Joins, Sorting and Memory lab, so the plans are easy to compare.
SET max_parallel_workers_per_gather = 0;
SET work_mem = '4MB';

\echo 'Before: Q1 reads the governed metric view, so it scans the whole fact table'
EXPLAIN (ANALYZE, BUFFERS)
SELECT b.branch_type, b.branch_code, t.term_code, sum(n.net_sales) AS net_sales
FROM mart.v_net_sales n
JOIN mart.dim_branch b USING (branch_key)
JOIN shared.dim_term t USING (term_key)
WHERE t.term_code <> 'NO_TERM'
GROUP BY ROLLUP (b.branch_type, b.branch_code, t.term_code);

-- The summary table: one row per branch per day, with the term of that day.
CREATE MATERIALIZED VIEW IF NOT EXISTS mart.mv_daily_branch_net_sales AS
SELECT branch_key,
       date_key,
       term_key,
       sum(net_sales) AS net_sales,
       count(*)       AS sales_lines
FROM mart.v_net_sales
GROUP BY branch_key, date_key, term_key
WITH NO DATA;

CREATE UNIQUE INDEX IF NOT EXISTS ux_mv_daily_branch_net_sales
    ON mart.mv_daily_branch_net_sales (branch_key, date_key, term_key);

REFRESH MATERIALIZED VIEW mart.mv_daily_branch_net_sales;
ANALYZE mart.mv_daily_branch_net_sales;

\echo 'Size of the fact table and of the summary table'
SELECT 'mart.fct_sales' AS table_name,
       (SELECT count(*) FROM mart.fct_sales) AS row_count,
       pg_relation_size('mart.fct_sales') / 8192 AS pages
UNION ALL
SELECT 'mart.mv_daily_branch_net_sales',
       (SELECT count(*) FROM mart.mv_daily_branch_net_sales),
       pg_relation_size('mart.mv_daily_branch_net_sales') / 8192;

\echo 'After: the same Q1 read from the summary table'
EXPLAIN (ANALYZE, BUFFERS)
SELECT b.branch_type, b.branch_code, t.term_code, sum(s.net_sales) AS net_sales
FROM mart.mv_daily_branch_net_sales s
JOIN mart.dim_branch b USING (branch_key)
JOIN shared.dim_term t USING (term_key)
WHERE t.term_code <> 'NO_TERM'
GROUP BY ROLLUP (b.branch_type, b.branch_code, t.term_code);

\echo 'Check: both ways give the same Q1 answer (rows_that_differ must be 0)'
WITH from_view AS (
    SELECT b.branch_type, b.branch_code, t.term_code, sum(n.net_sales) AS net_sales
    FROM mart.v_net_sales n
    JOIN mart.dim_branch b USING (branch_key)
    JOIN shared.dim_term t USING (term_key)
    WHERE t.term_code <> 'NO_TERM'
    GROUP BY ROLLUP (b.branch_type, b.branch_code, t.term_code)
), from_summary AS (
    SELECT b.branch_type, b.branch_code, t.term_code, sum(s.net_sales) AS net_sales
    FROM mart.mv_daily_branch_net_sales s
    JOIN mart.dim_branch b USING (branch_key)
    JOIN shared.dim_term t USING (term_key)
    WHERE t.term_code <> 'NO_TERM'
    GROUP BY ROLLUP (b.branch_type, b.branch_code, t.term_code)
)
SELECT (SELECT count(*) FROM from_view)    AS q1_rows,
       (SELECT count(*) FROM (
            (SELECT * FROM from_view EXCEPT ALL SELECT * FROM from_summary)
            UNION ALL
            (SELECT * FROM from_summary EXCEPT ALL SELECT * FROM from_view)
        ) d)                                AS rows_that_differ,
       (SELECT sum(net_sales) FROM mart.v_net_sales)               AS net_sales_in_view,
       (SELECT sum(net_sales) FROM mart.mv_daily_branch_net_sales) AS net_sales_in_summary;
