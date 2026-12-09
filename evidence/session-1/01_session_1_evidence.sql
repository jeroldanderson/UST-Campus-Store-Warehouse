\set ON_ERROR_STOP on
\pset pager off

\echo '1.1 Staging: source and staging row counts'
SELECT table_name, source_rows, staged_rows, source_rows = staged_rows AS counts_match
FROM (
    SELECT 'branches' AS table_name,
           (SELECT count(*) FROM src.branches) AS source_rows,
           (SELECT count(*) FROM stg.stg_branches) AS staged_rows
    UNION ALL SELECT 'products', (SELECT count(*) FROM src.products), (SELECT count(*) FROM stg.stg_products)
    UNION ALL SELECT 'customers', (SELECT count(*) FROM src.customers), (SELECT count(*) FROM stg.stg_customers)
    UNION ALL SELECT 'academic_calendar', (SELECT count(*) FROM src.academic_calendar), (SELECT count(*) FROM stg.stg_academic_calendar)
    UNION ALL SELECT 'sales', (SELECT count(*) FROM src.sales), (SELECT count(*) FROM stg.stg_sales)
    UNION ALL SELECT 'enroll_students', (SELECT count(*) FROM src.enroll_students), (SELECT count(*) FROM stg.stg_enroll_students)
    UNION ALL SELECT 'enroll_courses', (SELECT count(*) FROM src.enroll_courses), (SELECT count(*) FROM stg.stg_enroll_courses)
    UNION ALL SELECT 'enroll_enrollments', (SELECT count(*) FROM src.enroll_enrollments), (SELECT count(*) FROM stg.stg_enroll_enrollments)
) row_counts
ORDER BY table_name;

\echo '1.2 Cleaning rules and touched-row counts'
SELECT 'Remove exact duplicate or superseded receipt lines' AS problem_or_rule,
       'REJECT/DROP duplicate copies; keep newest/winner' AS fix_or_reject,
       count(*) AS rows_touched
FROM audit.sales_duplicate_removals
WHERE batch_name = 'session_1_initial'
UNION ALL
SELECT 'Trim and uppercase codes and methods',
       'FIX in staging-to-intermediate conversion',
       (SELECT count(*) FROM int.int_sales_clean)
UNION ALL
SELECT 'Reject invalid or unparseable sales',
       'REJECT into rej.rejected_rows',
       count(*)
FROM rej.rejected_rows
WHERE batch_name = 'session_1_initial';

\echo '1.3 Dimension row counts, including surrogate key -1 rows'
SELECT 'dim_customer' AS dimension, count(*) AS row_count
FROM mart.dim_customer
UNION ALL SELECT 'dim_term', count(*) FROM shared.dim_term
UNION ALL SELECT 'dim_branch', count(*) FROM mart.dim_branch
UNION ALL SELECT 'dim_product', count(*) FROM mart.dim_product
UNION ALL SELECT 'dim_date', count(*) FROM shared.dim_date
UNION ALL SELECT 'dim_college', count(*) FROM shared.dim_college
UNION ALL SELECT 'dim_program', count(*) FROM shared.dim_program
UNION ALL SELECT 'dim_student', count(*) FROM shared.dim_student;

SELECT customer_key, customer_id, customer_type, student_id, staff_no
FROM mart.dim_customer
WHERE customer_key = -1;

SELECT term_key, term_code, academic_year, term_name
FROM shared.dim_term
WHERE term_key = -1;

\echo '1.4 Fact row count and surrogate-key validity'
SELECT count(*) AS fact_rows
FROM mart.fct_sales;

SELECT count(*) AS fact_rows_with_missing_or_wrong_surrogate_keys
FROM mart.fct_sales f
LEFT JOIN shared.dim_date d ON d.date_key = f.date_key
LEFT JOIN shared.dim_term t ON t.term_key = f.term_key
LEFT JOIN mart.dim_branch b ON b.branch_key = f.branch_key
LEFT JOIN mart.dim_product p ON p.product_key = f.product_key
LEFT JOIN mart.dim_customer c ON c.customer_key = f.customer_key
WHERE d.date_key IS NULL
   OR t.term_key IS NULL
   OR b.branch_key IS NULL
   OR c.customer_key IS NULL
   OR p.product_key IS NULL
   OR f.sold_at < p.valid_from
   OR f.sold_at >= p.valid_to;

\echo '1.5 Audit totals: source = loaded + rejected + duplicates'
\i sql/04_tests/02_audit_totals.sql

\echo '1.6 Shared dimensions and college mappings'
SELECT 'dim_student' AS dimension, count(*) AS row_count FROM shared.dim_student
UNION ALL SELECT 'dim_program', count(*) FROM shared.dim_program
UNION ALL SELECT 'dim_college', count(*) FROM shared.dim_college
UNION ALL SELECT 'dim_term', count(*) FROM shared.dim_term;

SELECT college_key, college_code, college_name
FROM shared.dim_college
ORDER BY college_key;

SELECT c.customer_id, c.student_id, s.student_key, s.full_name,
       p.program_code, co.college_code, co.college_name
FROM mart.dim_customer c
LEFT JOIN shared.dim_student s ON s.student_id = c.student_id
LEFT JOIN shared.dim_program p ON p.program_key = s.program_key
LEFT JOIN shared.dim_college co ON co.college_key = p.college_key
WHERE c.customer_key <> -1
ORDER BY c.customer_id
LIMIT 20;

\echo '1.7 Data-quality test results'
SELECT test_name, failed_rows, passed, tested_at
FROM (
    SELECT DISTINCT ON (test_name) test_name, failed_rows, passed, tested_at
    FROM audit.dq_test_runs
    WHERE batch_name = 'session_1_initial'
    ORDER BY test_name, test_run_id DESC
) latest_tests
UNION ALL
-- Freshness test: stale branch feeds from sql/04_tests/03_freshness_alert.sql
SELECT 'freshness_branch_feed_within_2_days',
       count(DISTINCT branch_code),
       count(*) = 0,
       coalesce(max(checked_at), now())
FROM audit.freshness_alerts
WHERE batch_name = 'session_1_initial'
  AND load_date = DATE '2026-05-01'
ORDER BY test_name;

\echo '1.8 Reject reasons and sample rows'
SELECT reason, count(*) AS rejected_rows
FROM rej.rejected_rows
WHERE batch_name = 'session_1_initial'
GROUP BY reason
ORDER BY rejected_rows DESC, reason;

SELECT reject_id, source_table, reason, row_data
FROM rej.rejected_rows
WHERE batch_name = 'session_1_initial'
ORDER BY reject_id
LIMIT 3;

\echo '1.9 Stale branch alert as of 2026-05-01'
SELECT branch_code, load_date, newest_sale_date, days_since_newest, alert_message
FROM audit.freshness_alerts
WHERE batch_name = 'session_1_initial'
  AND load_date = DATE '2026-05-01'
ORDER BY alert_id DESC
LIMIT 10;

\echo '1.10 Fact-load lookup plan'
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
    LIMIT 1
) p ON true
LEFT JOIN mart.dim_customer c ON c.customer_id = s.customer_id;
