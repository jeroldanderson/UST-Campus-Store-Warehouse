\set ON_ERROR_STOP on
\pset pager off

-- Run from the repository root after sql/run_session_2.sql.
-- This evidence runner deliberately reapplies idempotent warehouse loads for
-- the change-log, rerun, and backfill checks.

\echo '2.1 Watermark load: before/after watermark and inserted/updated counts'
SELECT run_id, started_at, watermark_before, watermark_after,
       rows_picked_up, rows_inserted, rows_updated
FROM audit.cdc_load_runs
WHERE pipeline_name = 'sales'
ORDER BY run_id;

\echo '2.1 Corrected receipt line: original source version, corrected source version, loaded row'
WITH changed_keys AS (
    SELECT s.receipt_no, s.line_no
    FROM src.sales s
    GROUP BY receipt_no, line_no
    HAVING count(DISTINCT to_jsonb(s)) > 1
),
ranked_versions AS (
    SELECT s.*,
           row_number() OVER (
               PARTITION BY s.receipt_no, s.line_no
               ORDER BY s.updated_at::timestamp, to_jsonb(s)::text
           ) AS oldest_version,
           row_number() OVER (
               PARTITION BY s.receipt_no, s.line_no
               ORDER BY s.updated_at::timestamp DESC, to_jsonb(s)::text DESC
           ) AS newest_version
    FROM src.sales s
    JOIN changed_keys k USING (receipt_no, line_no)
),
example_key AS (
    SELECT receipt_no, line_no
    FROM changed_keys
    ORDER BY receipt_no, line_no
    LIMIT 1
)
SELECT 'source_before' AS version,
       s.receipt_no, s.line_no, s.sold_at, s.quantity, s.unit_price,
       s.discount, s.line_total, s.updated_at
FROM ranked_versions s
JOIN example_key k USING (receipt_no, line_no)
WHERE s.oldest_version = 1
UNION ALL
SELECT 'source_after',
       s.receipt_no, s.line_no, s.sold_at, s.quantity, s.unit_price,
       s.discount, s.line_total, s.updated_at
FROM ranked_versions s
JOIN example_key k USING (receipt_no, line_no)
WHERE s.newest_version = 1
UNION ALL
SELECT 'warehouse_current',
       f.receipt_no, f.line_no::text, f.sold_at::text, f.quantity::text,
       f.unit_price::text, f.discount_amount::text, f.line_amount::text,
       f.source_updated_at::text
FROM mart.fct_sales f
JOIN example_key k
  ON k.receipt_no = f.receipt_no
 AND CASE WHEN k.line_no ~ '^[0-9]+$'
          THEN k.line_no::integer END = f.line_no
ORDER BY receipt_no, version;

\echo '2.1 Audit totals are emitted at the correct checkpoint by sql/run_session_2.sql immediately after the first watermark load.'

\echo '2.2 Change-log events applied and last LSN by run'
\echo 'Apply the same change log again; this should record zero new events.'
\i sql/05_cdc/02_change_log_load.sql
SELECT r.run_id, r.run_at, r.events_read,
       r.inserts_applied, r.updates_applied, r.deletes_applied, r.last_lsn
FROM audit.change_log_runs r
ORDER BY r.run_id;

\echo '2.2 Idempotency: the second application reads/applies nothing and saves the same LSN'
WITH latest_two AS (
    SELECT r.*,
           row_number() OVER (ORDER BY r.run_id DESC) AS reverse_run
    FROM audit.change_log_runs r
    ORDER BY r.run_id DESC
    LIMIT 2
),
latest AS (
    SELECT * FROM latest_two WHERE reverse_run = 1
),
previous AS (
    SELECT * FROM latest_two WHERE reverse_run = 2
)
SELECT previous.run_id AS first_application_run,
       latest.run_id AS second_application_run,
       latest.events_read AS second_run_events_read,
       latest.inserts_applied AS second_run_inserts,
       latest.updates_applied AS second_run_updates,
       latest.deletes_applied AS second_run_deletes,
       previous.last_lsn AS first_run_last_lsn,
       latest.last_lsn AS second_run_last_lsn,
       (previous.run_id IS NOT NULL
        AND latest.events_read = 0
        AND latest.inserts_applied = 0
        AND latest.updates_applied = 0
        AND latest.deletes_applied = 0
        AND latest.last_lsn = previous.last_lsn) AS rerun_is_noop
FROM latest
LEFT JOIN previous ON true;

\echo '2.2 Deleted keys are absent from the fact table'
SELECT d.receipt_no, d.line_no, d.deleted_lsn,
       EXISTS (
           SELECT 1
           FROM mart.fct_sales f
           WHERE f.receipt_no = d.receipt_no
             AND f.line_no = d.line_no
       ) AS deleted_row_still_present
FROM audit.deleted_sales d
ORDER BY d.deleted_lsn, d.receipt_no, d.line_no;

\echo '2.2 Change-log updates are present in the final fact table'
SELECT receipt_no, line_no, quantity, unit_price, line_amount,
       source_updated_at
FROM mart.fct_sales
WHERE (receipt_no, line_no) IN (
    ('CNT-CARP-20260506-0007', 2),
    ('CNT-TYK-20260506-0005', 1)
)
ORDER BY receipt_no;

\echo '2.3 SCD Type 2 versions and sales mapped before/after the effective change'
SELECT p.product_code, p.product_name, p.unit_price,
       c.old_price, c.new_price, c.effective_at,
       p.valid_from, p.valid_to, p.is_current,
       count(f.sales_key) FILTER (WHERE f.sold_at < c.effective_at) AS sales_before_change,
       count(f.sales_key) FILTER (WHERE f.sold_at >= c.effective_at) AS sales_at_or_after_change,
       COALESCE(bool_and(f.sold_at >= p.valid_from AND f.sold_at < p.valid_to)
                    FILTER (WHERE f.sales_key IS NOT NULL), true) AS all_joined_sales_within_version
FROM audit.scd2_load_runs c
JOIN mart.dim_product p ON p.product_code = c.product_code
LEFT JOIN mart.fct_sales f ON f.product_key = p.product_key
GROUP BY p.product_code, p.product_name, p.unit_price,
         c.old_price, c.new_price, c.effective_at,
         p.valid_from, p.valid_to, p.is_current
ORDER BY p.product_code, p.valid_from;

\echo '2.4 Late sales use the product price effective on the sale date'
SELECT f.receipt_no, f.line_no, f.sold_at, f.order_channel,
       p.product_code, f.unit_price AS transaction_unit_price,
       p.unit_price AS effective_dimension_price,
       p.valid_from, p.valid_to,
       f.sold_at >= p.valid_from AND f.sold_at < p.valid_to AS effective_version_matches,
       f.unit_price = p.unit_price AS price_matches_effective_version
FROM mart.fct_sales f
JOIN mart.dim_product p USING (product_key)
WHERE f.receipt_no IN (
    'CNT-TYK-20260513-9001',
    'CNT-TYK-20260514-9002'
)
ORDER BY f.receipt_no, f.line_no;

\echo '2.5 New order_channel column in staging and mart'
SELECT table_schema, table_name, column_name, data_type
FROM information_schema.columns
WHERE column_name = 'order_channel'
  AND ((table_schema = 'stg' AND table_name = 'stg_sales')
    OR (table_schema = 'int' AND table_name = 'int_sales_clean')
    OR (table_schema = 'mart' AND table_name = 'fct_sales'))
ORDER BY table_schema, table_name;

\echo '2.5 Existing pre-upgrade facts remain valid; NULL channel is expected for old rows'
SELECT count(*) FILTER (WHERE f.sold_at < TIMESTAMP '2026-05-18 08:05:30') AS old_fact_rows,
       count(*) FILTER (
           WHERE f.sold_at < TIMESTAMP '2026-05-18 08:05:30'
             AND f.order_channel IS NULL
       ) AS old_rows_without_channel_as_expected,
       count(*) FILTER (
           WHERE f.sold_at < TIMESTAMP '2026-05-18 08:05:30'
             AND (d.date_key IS NULL OR t.term_key IS NULL
                  OR b.branch_key IS NULL OR p.product_key IS NULL
                  OR c.customer_key IS NULL
                  OR f.sold_at < p.valid_from OR f.sold_at >= p.valid_to)
       ) AS old_rows_with_missing_or_wrong_dimension_keys,
       count(*) FILTER (
           WHERE f.sold_at < TIMESTAMP '2026-05-18 08:05:30'
             AND f.line_amount <> f.quantity * f.unit_price - f.discount_amount
       ) AS old_rows_with_invalid_amount
FROM mart.fct_sales f
LEFT JOIN shared.dim_date d ON d.date_key = f.date_key
LEFT JOIN shared.dim_term t ON t.term_key = f.term_key
LEFT JOIN mart.dim_branch b ON b.branch_key = f.branch_key
LEFT JOIN mart.dim_product p ON p.product_key = f.product_key
LEFT JOIN mart.dim_customer c ON c.customer_key = f.customer_key;

\echo '2.5 ADR-003: order_channel is a receipt-line fact attribute; old rows remain NULL'
SELECT 'ADR-003 in docs/03_ADR-001_architecture.md: order_channel belongs on stg.stg_sales, int.int_sales_clean, and mart.fct_sales because it describes the individual receipt line. It is not a dimension; pre-upgrade values remain NULL and are not guessed.' AS adr_evidence;

\echo '2.6 Capture totals, rerun the warehouse transformations, and compare totals'
CREATE TEMP TABLE whole_load_evidence_before AS
SELECT count(*) AS fact_rows,
       coalesce(sum(CASE WHEN txn_type = 'SALE' THEN line_amount
                         WHEN txn_type = 'REFUND' THEN -line_amount
                         ELSE 0 END), 0) AS net_sales
FROM mart.fct_sales;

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

\echo '2.8 SQL layer inventory; also attach a repository-tree screenshot for the PDF'
SELECT table_schema AS warehouse_layer, table_name
FROM information_schema.tables
WHERE table_schema IN ('stg', 'int', 'mart')
  AND table_type IN ('BASE TABLE', 'VIEW', 'FOREIGN')
ORDER BY CASE table_schema WHEN 'stg' THEN 1 WHEN 'int' THEN 2 WHEN 'mart' THEN 3 END,
         table_name;

\echo '2.9 Analytical SQL Q1-Q6 and subtotal checks'
\i sql/06_analytics/business_questions.sql

\echo '2.10 Governed net-sales definition and one matching total'
SELECT pg_get_viewdef('mart.v_net_sales'::regclass, true) AS governed_metric_definition;
SELECT sum(net_sales) AS total_net_sales
FROM mart.v_net_sales;

\echo '2.12 Q1 plan before/after the summary table, including output-equivalence check'
\i sql/06_analytics/02_q1_summary_table_plan.sql
