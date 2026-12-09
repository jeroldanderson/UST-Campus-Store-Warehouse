\set ON_ERROR_STOP on
\pset pager off

-- Run from the repository root after sql/run_session_2.sql.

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
