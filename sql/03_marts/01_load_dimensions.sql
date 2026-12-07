-- SESSION 1, task 3: Load shared and mart dimensions before the sales fact
-- Safe to rerun: natural-key upserts refresh the initial dimension attributes.
\set ON_ERROR_STOP on

BEGIN;

INSERT INTO shared.dim_term
    (term_key, term_code, academic_year, term_name, start_date, end_date)
VALUES (-1, 'NO_TERM', 'N/A', 'No term', NULL, NULL)
ON CONFLICT (term_code) DO UPDATE
SET term_key = EXCLUDED.term_key,
    academic_year = EXCLUDED.academic_year,
    term_name = EXCLUDED.term_name,
    start_date = EXCLUDED.start_date,
    end_date = EXCLUDED.end_date;

INSERT INTO shared.dim_term
    (term_key, term_code, academic_year, term_name, start_date, end_date)
SELECT replace(term_code, '-', '')::integer,
       term_code, academic_year, term_name, start_date::date, end_date::date
FROM src.academic_calendar
ON CONFLICT (term_code) DO UPDATE
SET term_key = EXCLUDED.term_key,
    academic_year = EXCLUDED.academic_year,
    term_name = EXCLUDED.term_name,
    start_date = EXCLUDED.start_date,
    end_date = EXCLUDED.end_date;

INSERT INTO shared.dim_date (
    date_key, full_date, day_name, day_of_week, week_of_year,
    month_no, month_name, year_month, quarter_no, year_no,
    is_weekend, is_exam_week, term_key
)
SELECT to_char(d.full_date, 'YYYYMMDD')::integer,
       d.full_date,
       trim(to_char(d.full_date, 'Day')),
       extract(isodow FROM d.full_date)::smallint,
       extract(week FROM d.full_date)::smallint,
       extract(month FROM d.full_date)::smallint,
       trim(to_char(d.full_date, 'Month')),
       to_char(d.full_date, 'YYYY-MM'),
       extract(quarter FROM d.full_date)::smallint,
       extract(year FROM d.full_date)::smallint,
       extract(isodow FROM d.full_date) IN (6, 7),
       EXISTS (
           SELECT 1
           FROM src.academic_calendar c
           WHERE d.full_date BETWEEN c.prelim_exam_start::date AND c.prelim_exam_end::date
              OR d.full_date BETWEEN c.final_exam_start::date AND c.final_exam_end::date
       ),
       COALESCE((
           SELECT replace(c.term_code, '-', '')::integer
           FROM src.academic_calendar c
           WHERE d.full_date BETWEEN c.start_date::date AND c.end_date::date
           ORDER BY c.start_date::date
           LIMIT 1
       ), -1)
FROM generate_series(
         DATE '2025-08-01',
         DATE '2026-07-31',
         INTERVAL '1 day'
     ) AS generated(full_date)
CROSS JOIN LATERAL (SELECT generated.full_date::date AS full_date) AS d
ON CONFLICT (full_date) DO UPDATE
SET date_key = EXCLUDED.date_key,
    day_name = EXCLUDED.day_name,
    day_of_week = EXCLUDED.day_of_week,
    week_of_year = EXCLUDED.week_of_year,
    month_no = EXCLUDED.month_no,
    month_name = EXCLUDED.month_name,
    year_month = EXCLUDED.year_month,
    quarter_no = EXCLUDED.quarter_no,
    year_no = EXCLUDED.year_no,
    is_weekend = EXCLUDED.is_weekend,
    is_exam_week = EXCLUDED.is_exam_week,
    term_key = EXCLUDED.term_key;

INSERT INTO mart.dim_branch (branch_code, branch_name, branch_type, building)
SELECT branch_code, branch_name, branch_type, building
FROM int.int_branches_clean
ON CONFLICT (branch_code) DO UPDATE
SET branch_name = EXCLUDED.branch_name,
    branch_type = EXCLUDED.branch_type,
    building = EXCLUDED.building;

INSERT INTO mart.dim_product (
    product_code, product_name, category, unit_price,
    valid_from, valid_to, is_current
)
SELECT product_code, product_name, category, unit_price,
       source_updated_at, TIMESTAMP '9999-12-31', true
FROM int.int_products_clean
ON CONFLICT (product_code, valid_from) DO UPDATE
SET product_name = EXCLUDED.product_name,
    category = EXCLUDED.category,
    unit_price = EXCLUDED.unit_price,
    valid_to = EXCLUDED.valid_to,
    is_current = EXCLUDED.is_current;

INSERT INTO mart.dim_customer
    (customer_key, customer_id, customer_type, student_id, staff_no)
VALUES (-1, 'UNKNOWN', 'UNKNOWN', NULL, NULL)
ON CONFLICT (customer_id) DO UPDATE
SET customer_key = EXCLUDED.customer_key,
    customer_type = EXCLUDED.customer_type,
    student_id = EXCLUDED.student_id,
    staff_no = EXCLUDED.staff_no;

INSERT INTO mart.dim_customer
    (customer_id, customer_type, student_id, staff_no)
SELECT customer_id, customer_type, student_id, staff_no
FROM int.int_customers_clean
ON CONFLICT (customer_id) DO UPDATE
SET customer_type = EXCLUDED.customer_type,
    student_id = EXCLUDED.student_id,
    staff_no = EXCLUDED.staff_no;

COMMIT;

SELECT 'shared.dim_term' AS dimension, count(*) AS rows FROM shared.dim_term
UNION ALL
SELECT 'shared.dim_date', count(*) FROM shared.dim_date
UNION ALL
SELECT 'mart.dim_branch', count(*) FROM mart.dim_branch
UNION ALL
SELECT 'mart.dim_product', count(*) FROM mart.dim_product
UNION ALL
SELECT 'mart.dim_customer', count(*) FROM mart.dim_customer
ORDER BY dimension;

\echo 'Sample rows: shared.dim_term'
SELECT * FROM shared.dim_term ORDER BY term_key LIMIT 5;
\echo 'Sample rows: shared.dim_date'
SELECT * FROM shared.dim_date ORDER BY full_date LIMIT 5;
\echo 'Sample rows: mart.dim_branch'
SELECT * FROM mart.dim_branch ORDER BY branch_key LIMIT 5;
\echo 'Sample rows: mart.dim_product'
SELECT * FROM mart.dim_product ORDER BY product_key LIMIT 5;
\echo 'Sample rows: mart.dim_customer'
SELECT * FROM mart.dim_customer ORDER BY customer_key LIMIT 5;
