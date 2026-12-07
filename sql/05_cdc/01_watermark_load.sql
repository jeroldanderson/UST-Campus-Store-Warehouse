-- SESSION 2, task 1a: CDC with a watermark                     Lead: ETL Engineer
-- 1. Write down your current watermark (largest updated_at you have loaded).
-- 2. Run source/02_source_changes_to_may07.sql   (the store kept selling)
-- 3. Load ONLY the rows with updated_at newer than your watermark. Some are new, some are
--    older rows that were corrected. Then move the watermark forward.
--
-- Evidence: watermark before and after, rows picked up, rows inserted vs rows updated,
-- one corrected row shown before and after, and the audit totals query again.

\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS audit;

CREATE TABLE IF NOT EXISTS audit.watermark_control (
    pipeline_name text PRIMARY KEY,
    current_watermark timestamp,
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS audit.cdc_load_runs (
    run_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pipeline_name text NOT NULL,
    started_at timestamptz NOT NULL DEFAULT now(),
    watermark_before timestamp,
    watermark_after timestamp,
    rows_picked_up bigint NOT NULL,
    rows_inserted bigint NOT NULL,
    rows_updated bigint NOT NULL
);

INSERT INTO audit.watermark_control (pipeline_name, current_watermark)
VALUES (
    'sales',
    (
        SELECT COALESCE(
            sales_updated_at_watermark,
            (SELECT max(updated_at)::timestamp FROM stg.stg_sales)
        )
        FROM stg.load_control
        WHERE batch_name = 'session_1_initial'
    )
)
ON CONFLICT (pipeline_name) DO NOTHING;

CREATE TEMP TABLE watermark_before ON COMMIT DROP AS
SELECT pipeline_name, current_watermark
FROM audit.watermark_control
WHERE pipeline_name = 'sales';

CREATE TEMP TABLE incoming_sales ON COMMIT DROP AS
WITH ranked AS (
    SELECT s.*,
           row_number() OVER (
               PARTITION BY s.receipt_no, s.line_no
               ORDER BY s.source_updated_at DESC,
                        s.source_row::text DESC
           ) AS duplicate_rank
    FROM int.int_sales_clean s
    WHERE s.source_updated_at >
          (SELECT current_watermark FROM watermark_before)
)
SELECT *
FROM ranked
WHERE duplicate_rank = 1;

CREATE TEMP TABLE existing_keys ON COMMIT DROP AS
SELECT receipt_no, line_no
FROM mart.fct_sales
WHERE (receipt_no, line_no) IN (
    SELECT receipt_no, line_no FROM incoming_sales
);

INSERT INTO mart.fct_sales (
    receipt_no, line_no, date_key, term_key, branch_key, product_key,
    customer_key, txn_type, payment_method, quantity, unit_price,
    discount_amount, line_amount, sold_at, source_updated_at, order_channel
)
SELECT s.receipt_no, s.line_no, d.date_key, d.term_key, b.branch_key,
       p.product_key, COALESCE(c.customer_key, -1), s.txn_type,
       s.payment_method, s.quantity, s.unit_price, s.discount_amount,
       s.line_amount, s.sold_at, s.source_updated_at, s.order_channel
FROM incoming_sales s
JOIN shared.dim_date d ON d.full_date = s.sold_at::date
JOIN mart.dim_branch b ON b.branch_code = s.branch_code
JOIN LATERAL (
    SELECT dp.product_key
    FROM mart.dim_product dp
    WHERE dp.product_code = s.product_code
      AND s.sold_at >= dp.valid_from
      AND s.sold_at < dp.valid_to
    LIMIT 1
) p ON true
LEFT JOIN mart.dim_customer c ON c.customer_id = s.customer_id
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

UPDATE audit.watermark_control
SET current_watermark = GREATEST(
        current_watermark,
        COALESCE((SELECT max(source_updated_at) FROM incoming_sales), current_watermark)
    ),
    updated_at = now()
WHERE pipeline_name = 'sales';

INSERT INTO audit.cdc_load_runs (
    pipeline_name, watermark_before, watermark_after,
    rows_picked_up, rows_inserted, rows_updated
)
SELECT 'sales',
       w.current_watermark,
       a.current_watermark,
       (SELECT count(*) FROM incoming_sales),
       (SELECT count(*) FROM incoming_sales i
        WHERE NOT EXISTS (
            SELECT 1 FROM existing_keys e
            WHERE e.receipt_no = i.receipt_no AND e.line_no = i.line_no
        )),
       (SELECT count(*) FROM incoming_sales i
        WHERE EXISTS (
            SELECT 1 FROM existing_keys e
            WHERE e.receipt_no = i.receipt_no AND e.line_no = i.line_no
        ))
FROM watermark_before w
CROSS JOIN audit.watermark_control a
WHERE w.pipeline_name = 'sales'
  AND a.pipeline_name = 'sales';

COMMIT;

SELECT
    w.current_watermark AS watermark_before,
    r.watermark_after,
    r.rows_picked_up,
    r.rows_inserted,
    r.rows_updated
FROM audit.watermark_control w
CROSS JOIN LATERAL (
    SELECT *
    FROM audit.cdc_load_runs
    WHERE pipeline_name = 'sales'
    ORDER BY run_id DESC
    LIMIT 1
) r
WHERE w.pipeline_name = 'sales';
