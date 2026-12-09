\set ON_ERROR_STOP on
\pset pager off

-- Run from the repository root after sql/run_session_2.sql.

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
