-- SESSION 1, task 3: Resolve surrogate keys and load one row per receipt line
-- Natural-key upsert makes this safe to rerun and supports later CDC corrections.
\set ON_ERROR_STOP on

BEGIN;

-- The load skips sales that the change log deleted (Session 2). The table is created here too, with
-- the same definition as in sql/05_cdc/02_change_log_load.sql, so this Session 1 file also runs on a
-- fresh database where Session 2 has not run yet.
CREATE TABLE IF NOT EXISTS audit.deleted_sales (
    receipt_no text NOT NULL,
    line_no integer NOT NULL,
    deleted_lsn bigint NOT NULL,
    deleted_at timestamp,
    PRIMARY KEY (receipt_no, line_no)
);

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM int.int_sales_clean s
        LEFT JOIN shared.dim_date d ON d.full_date = s.sold_at::date
        LEFT JOIN mart.dim_branch b ON b.branch_code = s.branch_code
        LEFT JOIN LATERAL (
            SELECT p.product_key
            FROM mart.dim_product p
            WHERE p.product_code = s.product_code
              AND s.sold_at >= p.valid_from
              AND s.sold_at < p.valid_to
            ORDER BY p.valid_from DESC
            LIMIT 1
        ) p ON true
        WHERE d.date_key IS NULL OR b.branch_key IS NULL OR p.product_key IS NULL
    ) THEN
        RAISE EXCEPTION 'A cleaned sale has no matching date, branch, or effective product dimension row';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM mart.dim_customer WHERE customer_key = -1
    ) THEN
        RAISE EXCEPTION 'mart.dim_customer is missing the required unknown buyer row (customer_key -1)';
    END IF;
END
$$;

INSERT INTO mart.fct_sales (
    receipt_no, line_no, date_key, term_key, branch_key, product_key, customer_key,
    txn_type, payment_method, quantity, unit_price, discount_amount, line_amount,
    sold_at, source_updated_at, order_channel
)
SELECT s.receipt_no,
       s.line_no,
       d.date_key,
       d.term_key,
       b.branch_key,
       p.product_key,
       COALESCE(c.customer_key, -1),
       s.txn_type,
       s.payment_method,
       s.quantity,
       s.unit_price,
       s.discount_amount,
       s.line_amount,
       s.sold_at,
       s.source_updated_at,
       s.order_channel
FROM int.int_sales_clean s
JOIN shared.dim_date d ON d.full_date = s.sold_at::date
JOIN mart.dim_branch b ON b.branch_code = s.branch_code
JOIN LATERAL (
    SELECT dp.product_key
    FROM mart.dim_product dp
    WHERE dp.product_code = s.product_code
      AND s.sold_at >= dp.valid_from
      AND s.sold_at < dp.valid_to
    ORDER BY dp.valid_from DESC
    LIMIT 1
) p ON true
LEFT JOIN mart.dim_customer c
  ON c.customer_id = s.customer_id
WHERE NOT EXISTS (
    SELECT 1
    FROM audit.deleted_sales d
    WHERE d.receipt_no = s.receipt_no
      AND d.line_no = s.line_no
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

COMMIT;

SELECT count(*) AS fact_rows FROM mart.fct_sales;

SELECT count(*) AS fact_rows_with_missing_dimension_keys
FROM mart.fct_sales f
LEFT JOIN shared.dim_date d ON d.date_key = f.date_key
LEFT JOIN shared.dim_term t ON t.term_key = f.term_key
LEFT JOIN mart.dim_branch b ON b.branch_key = f.branch_key
LEFT JOIN mart.dim_product p ON p.product_key = f.product_key
LEFT JOIN mart.dim_customer c ON c.customer_key = f.customer_key
WHERE d.date_key IS NULL OR t.term_key IS NULL OR b.branch_key IS NULL
   OR p.product_key IS NULL OR c.customer_key IS NULL;

SELECT count(*) AS sales_mapped_to_unknown_customer
FROM mart.fct_sales
WHERE customer_key = -1;

\echo 'Five sample fact rows with dimension labels'
SELECT f.sales_key, f.receipt_no, f.line_no, f.sold_at, f.txn_type, f.quantity,
       f.unit_price, f.discount_amount, f.line_amount,
       b.branch_code, p.product_code, p.product_name,
       c.customer_id, d.term_code
FROM mart.fct_sales f
JOIN mart.dim_branch b USING (branch_key)
JOIN mart.dim_product p USING (product_key)
JOIN mart.dim_customer c USING (customer_key)
JOIN shared.dim_date dd ON dd.date_key = f.date_key
JOIN shared.dim_term d ON d.term_key = f.term_key
ORDER BY f.sold_at, f.receipt_no, f.line_no
LIMIT 5;

\echo 'Lookup plan for the fact load (EXPLAIN ANALYZE executes this read-only lookup)'
EXPLAIN (ANALYZE, BUFFERS)
SELECT s.receipt_no, s.line_no, d.date_key, d.term_key, b.branch_key,
       p.product_key, COALESCE(c.customer_key, -1) AS customer_key
FROM int.int_sales_clean s
JOIN shared.dim_date d ON d.full_date = s.sold_at::date
JOIN mart.dim_branch b ON b.branch_code = s.branch_code
JOIN LATERAL (
    SELECT dp.product_key
    FROM mart.dim_product dp
    WHERE dp.product_code = s.product_code
      AND s.sold_at >= dp.valid_from
      AND s.sold_at < dp.valid_to
    ORDER BY dp.valid_from DESC
    LIMIT 1
) p ON true
LEFT JOIN mart.dim_customer c ON c.customer_id = s.customer_id;
