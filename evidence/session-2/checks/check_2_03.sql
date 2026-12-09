\set ON_ERROR_STOP on
\pset pager off

-- Run from the repository root after sql/run_session_2.sql.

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
