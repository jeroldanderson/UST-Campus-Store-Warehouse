\set ON_ERROR_STOP on
\pset pager off

-- Run from the repository root after sql/run_session_2.sql.

\echo '2.6 Capture totals, rerun the warehouse transformations, and compare totals'
CREATE TEMP TABLE whole_load_evidence_before AS
SELECT count(*) AS fact_rows,
       coalesce(sum(CASE WHEN txn_type = 'SALE' THEN line_amount
                         WHEN txn_type = 'REFUND' THEN -line_amount
                         ELSE 0 END), 0) AS net_sales
FROM mart.fct_sales;

\echo ''
\echo '##### NOT NEEDED FOR PDF: the reruns below print a lot of output, ignore it #####'
\i sql/01_staging/01_stage_source.sql
\i sql/02_intermediate/01_clean_sales.sql
\i sql/02_intermediate/02_clean_dimensions.sql
\i sql/02_intermediate/03_clean_enrollment.sql
\i sql/03_marts/01_load_dimensions.sql
\i sql/03_marts/03_shared_dimensions.sql
\i sql/03_marts/02_load_fct_sales.sql
\i sql/05_cdc/01_watermark_load.sql
\i sql/05_cdc/02_change_log_load.sql
\i sql/05_cdc/03_scd2_product_price.sql
\i sql/05_cdc/04_late_data_and_new_column.sql
\i sql/05_cdc/05_rerun_and_backfill.sql
\i sql/05_cdc/05_rerun_and_backfill.sql

\echo ''
\echo '##### NOT NEEDED FOR PDF: end of rerun output #####'
\echo ''
\echo '=================== START HERE: screenshot for PDF (2.6) ==================='
WITH whole_load_evidence_after AS (
    SELECT count(*) AS fact_rows,
           coalesce(sum(CASE WHEN txn_type = 'SALE' THEN line_amount
                             WHEN txn_type = 'REFUND' THEN -line_amount
                             ELSE 0 END), 0) AS net_sales
    FROM mart.fct_sales
)
SELECT b.fact_rows AS rows_before, a.fact_rows AS rows_after,
       b.net_sales AS net_sales_before, a.net_sales AS net_sales_after,
       b.fact_rows = a.fact_rows AND b.net_sales = a.net_sales AS rerun_totals_match,
       (SELECT count(*)
        FROM audit.deleted_sales d
        JOIN mart.fct_sales f USING (receipt_no, line_no)) AS deleted_rows_still_present
FROM whole_load_evidence_before b
CROSS JOIN whole_load_evidence_after a;
\echo '=================== END HERE: screenshot for PDF (2.6) ====================='
\echo '(Show rerun_totals_match = t and deleted_rows_still_present = 0)'
