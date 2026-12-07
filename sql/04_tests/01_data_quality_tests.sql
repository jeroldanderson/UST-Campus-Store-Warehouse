-- SESSION 1, task 6: Data-quality tests for the loaded sales star
-- Each test emits failing rows; zero rows means that test passed.
\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS audit;
CREATE SCHEMA IF NOT EXISTS rej;

CREATE TABLE IF NOT EXISTS audit.dq_test_runs (
    test_run_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_name text NOT NULL,
    test_name text NOT NULL,
    tested_at timestamptz NOT NULL DEFAULT now(),
    failed_rows bigint NOT NULL,
    passed boolean NOT NULL
);

CREATE TABLE IF NOT EXISTS audit.dq_test_failures (
    failure_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_name text NOT NULL,
    test_name text NOT NULL,
    tested_at timestamptz NOT NULL DEFAULT now(),
    source_table text NOT NULL,
    row_key text,
    row_data jsonb NOT NULL,
    reason text NOT NULL
);

CREATE TEMP TABLE dq_failures (
    test_name text NOT NULL,
    source_table text NOT NULL,
    row_key text,
    row_data jsonb NOT NULL,
    reason text NOT NULL
) ON COMMIT DROP;

INSERT INTO dq_failures
SELECT 'completeness', 'int.int_sales_clean',
       concat_ws(':', receipt_no, line_no::text),
       to_jsonb(s),
       'required sales field is blank or null'
FROM int.int_sales_clean s
WHERE NULLIF(btrim(receipt_no), '') IS NULL
   OR line_no IS NULL
   OR sold_at IS NULL
   OR NULLIF(btrim(branch_code), '') IS NULL
   OR NULLIF(btrim(product_code), '') IS NULL
   OR txn_type IS NULL
   OR quantity IS NULL
   OR unit_price IS NULL
   OR line_amount IS NULL
   OR source_updated_at IS NULL;

INSERT INTO dq_failures
SELECT 'validity', 'int.int_sales_clean',
       concat_ws(':', receipt_no, line_no::text),
       to_jsonb(s),
       concat_ws('; ',
           CASE WHEN txn_type NOT IN ('SALE', 'REFUND') THEN 'invalid txn_type' END,
           CASE WHEN quantity <= 0 THEN 'quantity must be positive' END,
           CASE WHEN unit_price < 0 THEN 'unit_price must be nonnegative' END,
           CASE WHEN discount_amount < 0 THEN 'discount must be nonnegative' END,
           CASE WHEN line_amount <= 0 THEN 'line_amount must be positive' END,
           CASE WHEN payment_method NOT IN ('CASH', 'GCASH', 'CARD') THEN 'invalid payment_method' END
       )
FROM int.int_sales_clean s
WHERE txn_type NOT IN ('SALE', 'REFUND')
   OR quantity <= 0
   OR unit_price < 0
   OR discount_amount < 0
   OR line_amount <= 0
   OR payment_method NOT IN ('CASH', 'GCASH', 'CARD');

INSERT INTO dq_failures
SELECT 'uniqueness', 'mart.fct_sales',
       concat_ws(':', receipt_no, line_no::text),
       jsonb_build_object(
           'receipt_no', receipt_no,
           'line_no', line_no,
           'copies', count(*),
           'rows', jsonb_agg(to_jsonb(f))
       ),
       'receipt_no plus line_no is not unique'
FROM mart.fct_sales f
GROUP BY receipt_no, line_no
HAVING count(*) > 1;

INSERT INTO dq_failures
SELECT 'consistency', 'mart.fct_sales',
       concat_ws(':', f.receipt_no, f.line_no::text),
       to_jsonb(f),
       concat_ws('; ',
           CASE WHEN f.line_amount <> f.quantity * f.unit_price - f.discount_amount
                THEN 'line_amount does not match quantity * unit_price - discount' END,
           CASE WHEN d.date_key IS NULL THEN 'date_key has no dimension row' END,
           CASE WHEN t.term_key IS NULL THEN 'term_key has no dimension row' END,
           CASE WHEN b.branch_key IS NULL THEN 'branch_key has no dimension row' END,
           CASE WHEN p.product_key IS NULL THEN 'product_key has no dimension row' END,
           CASE WHEN c.customer_key IS NULL THEN 'customer_key has no dimension row' END
       )
FROM mart.fct_sales f
LEFT JOIN shared.dim_date d ON d.date_key = f.date_key
LEFT JOIN shared.dim_term t ON t.term_key = f.term_key
LEFT JOIN mart.dim_branch b ON b.branch_key = f.branch_key
LEFT JOIN mart.dim_product p ON p.product_key = f.product_key
LEFT JOIN mart.dim_customer c ON c.customer_key = f.customer_key
WHERE f.line_amount <> f.quantity * f.unit_price - f.discount_amount
   OR d.date_key IS NULL
   OR t.term_key IS NULL
   OR b.branch_key IS NULL
   OR p.product_key IS NULL
   OR c.customer_key IS NULL;

INSERT INTO audit.dq_test_runs
    (batch_name, test_name, tested_at, failed_rows, passed)
SELECT 'session_1_initial',
       tests.test_name,
       transaction_timestamp(),
       count(f.test_name),
       count(f.test_name) = 0
FROM (VALUES ('completeness'), ('validity'), ('uniqueness'), ('consistency')) AS tests(test_name)
LEFT JOIN dq_failures f ON f.test_name = tests.test_name
GROUP BY tests.test_name;

INSERT INTO audit.dq_test_failures
    (batch_name, test_name, tested_at, source_table, row_key, row_data, reason)
SELECT 'session_1_initial', test_name, transaction_timestamp(),
       source_table, row_key, row_data, reason
FROM dq_failures;

INSERT INTO rej.rejected_rows (batch_name, source_table, row_data, reason)
SELECT 'session_1_dq', source_table, row_data, reason
FROM dq_failures;

DO $$
DECLARE
    total_failures bigint;
BEGIN
    SELECT count(*) INTO total_failures FROM dq_failures;
    IF total_failures > 0 THEN
        RAISE WARNING 'Data-quality tests found % failing rows; details were saved to audit.dq_test_failures and rej.rejected_rows',
            total_failures;
    END IF;
END
$$;

COMMIT;

SELECT test_name, failed_rows, passed, tested_at
FROM audit.dq_test_runs
WHERE batch_name = 'session_1_initial'
ORDER BY test_run_id DESC
LIMIT 4;

\echo 'Failing rows from the latest run'
SELECT test_name, source_table, row_key, reason, row_data
FROM audit.dq_test_failures
WHERE batch_name = 'session_1_initial'
  AND tested_at = (SELECT max(tested_at)
                   FROM audit.dq_test_runs
                   WHERE batch_name = 'session_1_initial')
ORDER BY test_name, row_key;

\echo 'Rejects grouped by reason'
SELECT source_table, reason, count(*) AS rejected_rows
FROM rej.rejected_rows
WHERE batch_name IN ('session_1_initial', 'session_1_dq')
GROUP BY source_table, reason
ORDER BY source_table, reason;
