\set ON_ERROR_STOP on
\pset pager off

-- Run from the repository root after sql/run_session_2.sql.

\echo '2.12 Q1 plan before/after the summary table, including output-equivalence check'
\i sql/06_analytics/02_q1_summary_table_plan.sql
