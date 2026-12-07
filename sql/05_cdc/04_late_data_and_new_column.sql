-- SESSION 2, task 3: Late and changed data                     Lead: ETL Engineer
-- Run source/05_late_sales_and_new_column_may19.sql.
--   a) src.sales has a NEW COLUMN. Your staging load must not break, and old rows must stay valid.
--      Decide where the new column goes in the star schema and record it in your ADR.
--   b) Some sales arrive LATE: they were sold days ago, before the price change.
--      Check which dim_product row they point to.
--
-- Evidence: the new column in staging and in the mart, and the late sales joined to
-- dim_product showing the price that was true on the day of the sale.

\set ON_ERROR_STOP on

BEGIN;

ALTER TABLE stg.stg_sales ADD COLUMN IF NOT EXISTS order_channel text;
ALTER TABLE int.int_sales_clean ADD COLUMN IF NOT EXISTS order_channel text;
ALTER TABLE mart.fct_sales ADD COLUMN IF NOT EXISTS order_channel text;

CREATE TABLE IF NOT EXISTS audit.late_data_load_runs (
    run_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    loaded_at timestamptz NOT NULL DEFAULT now(),
    receipt_no text,
    line_no integer,
    sold_at timestamp,
    order_channel text,
    product_code text,
    effective_product_key integer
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
FROM int.int_sales_clean s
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
WHERE s.source_updated_at >= TIMESTAMP '2026-05-18 08:05:30'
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

INSERT INTO audit.late_data_load_runs (
    receipt_no, line_no, sold_at, order_channel,
    product_code, effective_product_key
)
SELECT s.receipt_no, s.line_no, s.sold_at, s.order_channel,
       s.product_code,
       (SELECT p.product_key
        FROM mart.dim_product p
        WHERE p.product_code = s.product_code
          AND s.sold_at >= p.valid_from
          AND s.sold_at < p.valid_to
        LIMIT 1)
FROM int.int_sales_clean s
WHERE s.receipt_no IN (
    'CNT-TYK-20260513-9001',
    'CNT-TYK-20260514-9002'
);

COMMIT;

SELECT column_name
FROM information_schema.columns
WHERE table_schema = 'stg'
  AND table_name = 'stg_sales'
  AND column_name = 'order_channel';

SELECT receipt_no, line_no, sold_at, order_channel, source_updated_at
FROM mart.fct_sales
WHERE receipt_no IN (
    'CNT-TYK-20260513-9001',
    'CNT-TYK-20260514-9002'
);

SELECT f.receipt_no, f.line_no, f.sold_at,
       f.order_channel, p.product_code, p.unit_price,
       p.valid_from, p.valid_to
FROM mart.fct_sales f
JOIN mart.dim_product p USING (product_key)
WHERE f.receipt_no IN (
    'CNT-TYK-20260513-9001',
    'CNT-TYK-20260514-9002'
);
