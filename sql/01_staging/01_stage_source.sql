-- SESSION 1, task 1: Staging                                   Lead: ETL Engineer
-- Copy every src table into a stg_ table WITHOUT changing it (same columns, all text).
-- Add only load details if you want them (batch id, loaded_at).
-- Save your starting watermark here: the largest src.sales.updated_at you staged.
--
-- Evidence: row counts of src.* next to stg.* (they must be equal).

\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS stg;

CREATE TABLE IF NOT EXISTS stg.stg_branches (LIKE src.branches);
CREATE TABLE IF NOT EXISTS stg.stg_products (LIKE src.products);
CREATE TABLE IF NOT EXISTS stg.stg_customers (LIKE src.customers);
CREATE TABLE IF NOT EXISTS stg.stg_academic_calendar (LIKE src.academic_calendar);
CREATE TABLE IF NOT EXISTS stg.stg_sales (LIKE src.sales);
CREATE TABLE IF NOT EXISTS stg.stg_enroll_students (LIKE src.enroll_students);
CREATE TABLE IF NOT EXISTS stg.stg_enroll_courses (LIKE src.enroll_courses);
CREATE TABLE IF NOT EXISTS stg.stg_enroll_enrollments (LIKE src.enroll_enrollments);

CREATE TABLE IF NOT EXISTS stg.load_control (
    batch_name text PRIMARY KEY,
    loaded_at timestamptz NOT NULL,
    sales_updated_at_watermark timestamp
);

ALTER TABLE stg.stg_sales ADD COLUMN IF NOT EXISTS order_channel text;

TRUNCATE TABLE
    stg.stg_branches,
    stg.stg_products,
    stg.stg_customers,
    stg.stg_academic_calendar,
    stg.stg_sales,
    stg.stg_enroll_students,
    stg.stg_enroll_courses,
    stg.stg_enroll_enrollments;

INSERT INTO stg.stg_branches SELECT * FROM src.branches;
INSERT INTO stg.stg_products SELECT * FROM src.products;
INSERT INTO stg.stg_customers SELECT * FROM src.customers;
INSERT INTO stg.stg_academic_calendar SELECT * FROM src.academic_calendar;
DO $$
DECLARE
    has_order_channel boolean;
BEGIN
    SELECT EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = 'src'
          AND table_name = 'sales'
          AND column_name = 'order_channel'
    ) INTO has_order_channel;

    IF has_order_channel THEN
        EXECUTE '
            INSERT INTO stg.stg_sales (
                receipt_no, line_no, sold_at, branch_code, product_code,
                customer_id, txn_type, quantity, unit_price, discount,
                line_total, payment_method, updated_at, order_channel
            )
            SELECT receipt_no, line_no, sold_at, branch_code, product_code,
                   customer_id, txn_type, quantity, unit_price, discount,
                   line_total, payment_method, updated_at, order_channel
            FROM src.sales';
    ELSE
        EXECUTE '
            INSERT INTO stg.stg_sales (
                receipt_no, line_no, sold_at, branch_code, product_code,
                customer_id, txn_type, quantity, unit_price, discount,
                line_total, payment_method, updated_at, order_channel
            )
            SELECT receipt_no, line_no, sold_at, branch_code, product_code,
                   customer_id, txn_type, quantity, unit_price, discount,
                   line_total, payment_method, updated_at, NULL
            FROM src.sales';
    END IF;
END
$$;
INSERT INTO stg.stg_enroll_students SELECT * FROM src.enroll_students;
INSERT INTO stg.stg_enroll_courses SELECT * FROM src.enroll_courses;
INSERT INTO stg.stg_enroll_enrollments SELECT * FROM src.enroll_enrollments;

INSERT INTO stg.load_control (batch_name, loaded_at, sales_updated_at_watermark)
SELECT 'session_1_initial', now(), max(updated_at::timestamp)
FROM stg.stg_sales
ON CONFLICT (batch_name) DO UPDATE
SET loaded_at = EXCLUDED.loaded_at,
    sales_updated_at_watermark =
        LEAST(
            COALESCE(stg.load_control.sales_updated_at_watermark, EXCLUDED.sales_updated_at_watermark),
            EXCLUDED.sales_updated_at_watermark
        );

COMMIT;

SELECT table_name, source_rows, staged_rows, source_rows = staged_rows AS counts_match
FROM (
    SELECT 'branches' AS table_name,
           (SELECT count(*) FROM src.branches) AS source_rows,
           (SELECT count(*) FROM stg.stg_branches) AS staged_rows
    UNION ALL
    SELECT 'products',
           (SELECT count(*) FROM src.products),
           (SELECT count(*) FROM stg.stg_products)
    UNION ALL
    SELECT 'customers',
           (SELECT count(*) FROM src.customers),
           (SELECT count(*) FROM stg.stg_customers)
    UNION ALL
    SELECT 'academic_calendar',
           (SELECT count(*) FROM src.academic_calendar),
           (SELECT count(*) FROM stg.stg_academic_calendar)
    UNION ALL
    SELECT 'sales',
           (SELECT count(*) FROM src.sales),
           (SELECT count(*) FROM stg.stg_sales)
    UNION ALL
    SELECT 'enroll_students',
           (SELECT count(*) FROM src.enroll_students),
           (SELECT count(*) FROM stg.stg_enroll_students)
    UNION ALL
    SELECT 'enroll_courses',
           (SELECT count(*) FROM src.enroll_courses),
           (SELECT count(*) FROM stg.stg_enroll_courses)
    UNION ALL
    SELECT 'enroll_enrollments',
           (SELECT count(*) FROM src.enroll_enrollments),
           (SELECT count(*) FROM stg.stg_enroll_enrollments)
) AS row_counts
ORDER BY table_name;

SELECT batch_name, loaded_at, sales_updated_at_watermark
FROM stg.load_control
WHERE batch_name = 'session_1_initial';
