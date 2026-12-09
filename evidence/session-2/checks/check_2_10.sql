\set ON_ERROR_STOP on
\pset pager off

-- Run from the repository root after sql/run_session_2.sql.

\echo '2.10 Governed net-sales definition and one matching total'
SELECT pg_get_viewdef('mart.v_net_sales'::regclass, true) AS governed_metric_definition;
SELECT sum(net_sales) AS total_net_sales
FROM mart.v_net_sales;
