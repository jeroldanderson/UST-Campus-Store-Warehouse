\set ON_ERROR_STOP on

\echo 'Session 2: change handling and analytics'

\echo 'Watermark CDC'
\i source/02_source_changes_to_may07.sql
\i sql/01_staging/01_stage_source.sql
\i sql/02_intermediate/01_clean_sales.sql
\i sql/05_cdc/01_watermark_load.sql
\echo 'Audit totals at the watermark checkpoint'
\i sql/04_tests/02_audit_totals.sql

\echo 'Change-log CDC'
\i source/03_change_log_may08_to_14.sql
\i sql/05_cdc/02_change_log_load.sql

\echo 'Product price SCD Type 2'
\i source/04_price_change_may15.sql
\i sql/05_cdc/03_scd2_product_price.sql
\i sql/01_staging/01_stage_source.sql
\i sql/02_intermediate/01_clean_sales.sql
\i sql/05_cdc/01_watermark_load.sql

\echo 'Late sales and new order_channel column'
\i source/05_late_sales_and_new_column_may19.sql
\i sql/01_staging/01_stage_source.sql
\i sql/02_intermediate/01_clean_sales.sql
\i sql/03_marts/02_load_fct_sales.sql
\i sql/05_cdc/04_late_data_and_new_column.sql

\echo 'Re-extract and backfill; run twice to demonstrate idempotency'
\i source/06_reextract_2026-03-17.sql
\i sql/05_cdc/05_rerun_and_backfill.sql
\i sql/05_cdc/05_rerun_and_backfill.sql

\echo 'Governed metric and analytical questions'
\i sql/03_marts/04_metric_net_sales.sql
\i sql/06_analytics/business_questions.sql
\i sql/06_analytics/02_q1_summary_table_plan.sql
