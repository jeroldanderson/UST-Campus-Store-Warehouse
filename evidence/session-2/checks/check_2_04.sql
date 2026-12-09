\set ON_ERROR_STOP on
\pset pager off

-- Run from the repository root after sql/run_session_2.sql.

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
