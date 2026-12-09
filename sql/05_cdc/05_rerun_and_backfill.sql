-- SESSION 2, task 4: Rerun and backfill                        Lead: ETL Engineer + Data Steward
-- a) RERUN. Run your whole load again from the start of the source. Totals must not change.
--    Check the rows that the change log deleted: did they come back?
-- b) BACKFILL. Run source/06_reextract_2026-03-17.sql. It re-sends ONE past day for all branches.
--    Most rows are already loaded; one branch's rows are new. Load the day. Then load it again.
--
-- Evidence: totals before the rerun and after it (equal); totals for 2026-03-17 before the
-- backfill, after it, and after loading it a second time; totals of every other day unchanged.

\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS stg;
CREATE SCHEMA IF NOT EXISTS audit;

CREATE TABLE IF NOT EXISTS stg.stg_sales_reextract_20260317 (LIKE src.sales_reextract_20260317);
ALTER TABLE stg.stg_sales_reextract_20260317
    ADD COLUMN IF NOT EXISTS order_channel text;

TRUNCATE TABLE stg.stg_sales_reextract_20260317;

INSERT INTO stg.stg_sales_reextract_20260317
SELECT receipt_no, line_no, sold_at, branch_code, product_code,
       customer_id, txn_type, quantity, unit_price, discount,
       line_total, payment_method, updated_at, NULL
FROM src.sales_reextract_20260317;

CREATE TABLE IF NOT EXISTS audit.rerun_backfill_runs (
    run_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_at timestamptz NOT NULL DEFAULT now(),
    run_type text NOT NULL,
    fact_row_count bigint NOT NULL,
    fact_net_sales numeric(14,2) NOT NULL,
    day_20260317_rows bigint,
    day_20260317_net_sales numeric(14,2),
    deleted_rows_remaining bigint
);

ALTER TABLE audit.rerun_backfill_runs
    ADD COLUMN IF NOT EXISTS fact_rows_before bigint,
    ADD COLUMN IF NOT EXISTS fact_net_sales_before numeric(14,2),
    ADD COLUMN IF NOT EXISTS day_20260317_rows_before bigint,
    ADD COLUMN IF NOT EXISTS day_20260317_net_sales_before numeric(14,2),
    ADD COLUMN IF NOT EXISTS other_day_rows_before bigint,
    ADD COLUMN IF NOT EXISTS other_day_net_sales_before numeric(14,2),
    ADD COLUMN IF NOT EXISTS other_day_rows_after bigint,
    ADD COLUMN IF NOT EXISTS other_day_net_sales_after numeric(14,2);

CREATE TEMP TABLE rerun_before ON COMMIT DROP AS
SELECT count(*) AS fact_rows,
       coalesce(sum(CASE WHEN txn_type='SALE' THEN line_amount
                         WHEN txn_type='REFUND' THEN -line_amount
                         ELSE 0 END), 0) AS net_sales,
       count(*) FILTER (WHERE sold_at::date = DATE '2026-03-17') AS day_rows,
       coalesce(sum(CASE WHEN txn_type='SALE' THEN line_amount
                         WHEN txn_type='REFUND' THEN -line_amount
                         ELSE 0 END)
                FILTER (WHERE sold_at::date = DATE '2026-03-17'), 0) AS day_net_sales,
       count(*) FILTER (WHERE sold_at::date <> DATE '2026-03-17') AS other_day_rows,
       coalesce(sum(CASE WHEN txn_type='SALE' THEN line_amount
                         WHEN txn_type='REFUND' THEN -line_amount
                         ELSE 0 END)
                FILTER (WHERE sold_at::date <> DATE '2026-03-17'), 0) AS other_day_net_sales
FROM mart.fct_sales;

CREATE TEMP TABLE backfill_winners ON COMMIT DROP AS
WITH ranked AS (
    SELECT r.*,
           row_number() OVER (
               PARTITION BY r.receipt_no, r.line_no
               ORDER BY r.updated_at::timestamp DESC,
                        r.source_row::text DESC
           ) AS duplicate_rank
    FROM (
        SELECT r.*,
               to_jsonb(r) AS source_row
        FROM stg.stg_sales_reextract_20260317 r
    ) r
)
SELECT *
FROM ranked
WHERE duplicate_rank = 1;

INSERT INTO mart.fct_sales (
    receipt_no, line_no, date_key, term_key, branch_key, product_key,
    customer_key, txn_type, payment_method, quantity, unit_price,
    discount_amount, line_amount, sold_at, source_updated_at, order_channel
)
SELECT r.receipt_no,
       r.line_no::integer,
       d.date_key,
       d.term_key,
       b.branch_key,
       p.product_key,
       COALESCE(c.customer_key, -1),
       upper(btrim(r.txn_type)),
       upper(btrim(r.payment_method)),
       r.quantity::integer,
       r.unit_price::numeric,
       CASE WHEN COALESCE(btrim(r.discount), '') = '' THEN 0
            ELSE r.discount::numeric END,
       r.line_total::numeric,
       r.sold_at::timestamp,
       r.updated_at::timestamp,
       r.order_channel
FROM backfill_winners r
JOIN shared.dim_date d ON d.full_date = r.sold_at::timestamp::date
JOIN mart.dim_branch b ON b.branch_code = upper(btrim(r.branch_code))
JOIN LATERAL (
    SELECT dp.product_key
    FROM mart.dim_product dp
    WHERE dp.product_code = upper(btrim(r.product_code))
      AND r.sold_at::timestamp >= dp.valid_from
      AND r.sold_at::timestamp < dp.valid_to
    LIMIT 1
) p ON true
LEFT JOIN mart.dim_customer c
  ON c.customer_id = NULLIF(upper(btrim(r.customer_id)), '')
WHERE NOT EXISTS (
    SELECT 1
    FROM audit.deleted_sales d
    WHERE d.receipt_no = r.receipt_no
      AND d.line_no = r.line_no::integer
)
ON CONFLICT (receipt_no, line_no) DO UPDATE
SET date_key = EXCLUDED.date_key,
    term_key = EXCLUDED.term_key,
    branch_key = EXCLUDED.branch_key,
    product_key = EXCLUDED.product_key,
    customer_key = EXCLUDED.customer_key,
    txn_type = EXCLUDED.txn_type,
    payment_method = EXCLUDED.payment_method,
    quantity = EXCLUDED.quantity,
    unit_price = EXCLUDED.unit_price,
    discount_amount = EXCLUDED.discount_amount,
    line_amount = EXCLUDED.line_amount,
    sold_at = EXCLUDED.sold_at,
    source_updated_at = EXCLUDED.source_updated_at,
    order_channel = EXCLUDED.order_channel;

DELETE FROM mart.fct_sales f
WHERE EXISTS (
    SELECT 1
    FROM audit.deleted_sales d
    WHERE d.receipt_no = f.receipt_no
      AND d.line_no = f.line_no
);

CREATE TEMP TABLE rerun_after ON COMMIT DROP AS
SELECT count(*) AS fact_rows,
       coalesce(sum(CASE WHEN txn_type='SALE' THEN line_amount
                         WHEN txn_type='REFUND' THEN -line_amount
                         ELSE 0 END), 0) AS net_sales
FROM mart.fct_sales;

INSERT INTO audit.rerun_backfill_runs (
    run_type, fact_row_count, fact_net_sales,
    day_20260317_rows, day_20260317_net_sales,
    deleted_rows_remaining, fact_rows_before, fact_net_sales_before,
    day_20260317_rows_before, day_20260317_net_sales_before,
    other_day_rows_before, other_day_net_sales_before,
    other_day_rows_after, other_day_net_sales_after
)
SELECT 'rerun_backfill',
       (SELECT fact_rows FROM rerun_after),
       (SELECT net_sales FROM rerun_after),
       count(*) FILTER (WHERE sold_at::date = DATE '2026-03-17'),
       coalesce(sum(CASE WHEN sold_at::date = DATE '2026-03-17'
                         AND txn_type='SALE' THEN line_amount
                         WHEN sold_at::date = DATE '2026-03-17'
                         AND txn_type='REFUND' THEN -line_amount
                         ELSE 0 END), 0),
       (SELECT count(*) FROM audit.deleted_sales d
        JOIN mart.fct_sales f
          ON f.receipt_no=d.receipt_no AND f.line_no=d.line_no),
       (SELECT fact_rows FROM rerun_before),
       (SELECT net_sales FROM rerun_before),
       (SELECT day_rows FROM rerun_before),
       (SELECT day_net_sales FROM rerun_before),
       (SELECT other_day_rows FROM rerun_before),
       (SELECT other_day_net_sales FROM rerun_before),
       count(*) FILTER (WHERE sold_at::date <> DATE '2026-03-17'),
       coalesce(sum(CASE WHEN sold_at::date <> DATE '2026-03-17'
                         AND txn_type='SALE' THEN line_amount
                         WHEN sold_at::date <> DATE '2026-03-17'
                         AND txn_type='REFUND' THEN -line_amount
                         ELSE 0 END), 0)
FROM mart.fct_sales;

COMMIT;

SELECT *
FROM audit.rerun_backfill_runs
ORDER BY run_id DESC
LIMIT 5;
