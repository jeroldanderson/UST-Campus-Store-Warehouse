\set ON_ERROR_STOP on

\echo 'Watermark history'
SELECT * FROM audit.cdc_load_runs ORDER BY run_id;

\echo 'Change log application and reruns'
SELECT * FROM audit.change_log_runs ORDER BY run_id;
SELECT * FROM audit.deleted_sales ORDER BY deleted_lsn;

\echo 'SCD Type 2 changed products'
SELECT product_code, product_name, unit_price, valid_from, valid_to, is_current
FROM mart.dim_product
WHERE product_code IN ('CN-0001', 'CN-0012', 'BK-0003')
ORDER BY product_code, valid_from;

\echo 'Late sales and effective prices'
SELECT f.receipt_no, f.line_no, f.sold_at, f.order_channel,
       p.product_code, p.unit_price, p.valid_from, p.valid_to
FROM mart.fct_sales f
JOIN mart.dim_product p USING (product_key)
WHERE f.receipt_no IN (
    'CNT-TYK-20260513-9001',
    'CNT-TYK-20260514-9002'
);

\echo 'Backfill rerun totals'
SELECT * FROM audit.rerun_backfill_runs ORDER BY run_id;

\echo 'Governed net sales'
SELECT sum(net_sales) AS total_net_sales
FROM mart.v_net_sales;

\echo 'Row-level fact checks'
SELECT count(*) AS fact_rows,
       count(*) FILTER (WHERE order_channel IS NOT NULL) AS rows_with_order_channel,
       count(*) FILTER (
           WHERE EXISTS (
               SELECT 1
               FROM audit.deleted_sales d
               WHERE d.receipt_no = mart.fct_sales.receipt_no
                 AND d.line_no = mart.fct_sales.line_no
           )
       ) AS deleted_rows_still_present
FROM mart.fct_sales;
