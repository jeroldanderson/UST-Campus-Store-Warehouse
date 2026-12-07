-- SESSION 1, task 2: Cleaning rules for sales                  Lead: ETL Engineer
-- Turn stg.stg_sales into clean, typed rows. The rules for what is valid are in
-- docs/04_source_data_dictionary.md. For each rule decide: FIX it, or REJECT the row.
--   - trim and fix codes (letter case, spaces)
--   - standardize dates (sold_at comes in more than one format)
--   - remove exact duplicates
--   - when the same receipt line comes twice with different values, keep the right one
-- Every rejected row gets a reason. Never drop a row without a record.
--
-- Evidence: your list of cleaning rules, and a count of rows fixed by each rule.

\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS int;
CREATE SCHEMA IF NOT EXISTS rej;
CREATE SCHEMA IF NOT EXISTS audit;

CREATE TABLE IF NOT EXISTS int.int_sales_clean (
    receipt_no text NOT NULL,
    line_no integer NOT NULL,
    sold_at timestamp NOT NULL,
    branch_code text NOT NULL,
    product_code text NOT NULL,
    customer_id text,
    txn_type text NOT NULL,
    quantity integer NOT NULL,
    unit_price numeric(10,2) NOT NULL,
    discount_amount numeric(10,2) NOT NULL,
    line_amount numeric(12,2) NOT NULL,
    payment_method text NOT NULL,
    source_updated_at timestamp NOT NULL,
    order_channel text,
    source_row jsonb NOT NULL,
    PRIMARY KEY (receipt_no, line_no)
);

ALTER TABLE int.int_sales_clean ADD COLUMN IF NOT EXISTS order_channel text;

CREATE TABLE IF NOT EXISTS rej.rejected_rows (
    reject_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_name text NOT NULL,
    source_table text NOT NULL,
    row_data jsonb NOT NULL,
    reason text NOT NULL,
    rejected_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS audit.sales_duplicate_removals (
    removal_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_name text NOT NULL,
    receipt_no text,
    line_no text,
    removal_reason text NOT NULL,
    row_data jsonb NOT NULL,
    removed_at timestamptz NOT NULL DEFAULT now()
);

TRUNCATE TABLE int.int_sales_clean;
DELETE FROM rej.rejected_rows
WHERE batch_name = 'session_1_initial'
  AND source_table = 'src.sales';
DELETE FROM audit.sales_duplicate_removals
WHERE batch_name = 'session_1_initial';

CREATE TEMP TABLE sales_ranked ON COMMIT DROP AS
WITH duplicate_counts AS (
    SELECT receipt_no, line_no,
           count(*) AS copy_count,
           count(DISTINCT to_jsonb(s)) AS distinct_versions
    FROM stg.stg_sales s
    GROUP BY receipt_no, line_no
)
SELECT s.*,
       to_jsonb(s) AS source_row,
       d.copy_count,
       d.distinct_versions,
       row_number() OVER (
           PARTITION BY s.receipt_no, s.line_no
           ORDER BY s.updated_at DESC NULLS LAST, to_jsonb(s)::text DESC
       ) AS duplicate_rank
FROM stg.stg_sales s
JOIN duplicate_counts d
  ON d.receipt_no IS NOT DISTINCT FROM s.receipt_no
 AND d.line_no IS NOT DISTINCT FROM s.line_no;

INSERT INTO audit.sales_duplicate_removals
    (batch_name, receipt_no, line_no, removal_reason, row_data)
SELECT 'session_1_initial',
       receipt_no,
       line_no,
       CASE WHEN distinct_versions = 1
            THEN 'exact duplicate'
            ELSE 'superseded by newer updated_at'
       END,
       source_row
FROM sales_ranked
WHERE duplicate_rank > 1;

CREATE TEMP TABLE sales_parsed ON COMMIT DROP AS
SELECT source_row,
       NULLIF(btrim(receipt_no), '') AS clean_receipt_no,
       CASE
           WHEN btrim(line_no) ~ '^[0-9]+$' THEN
               CASE WHEN btrim(line_no)::numeric BETWEEN 1 AND 2147483647
                    THEN btrim(line_no)::integer
               END
       END AS clean_line_no,
       CASE
           WHEN btrim(sold_at) ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}$'
            AND pg_input_is_valid(btrim(sold_at), 'timestamp')
           THEN btrim(sold_at)::timestamp
           WHEN btrim(sold_at) ~ '^[0-9]{2}-[A-Za-z]{3}-[0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2}$'
            AND upper(substr(btrim(sold_at), 4, 3)) IN
                ('JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC')
            AND pg_input_is_valid(
                substr(btrim(sold_at), 8, 4) || '-' ||
                CASE upper(substr(btrim(sold_at), 4, 3))
                    WHEN 'JAN' THEN '01' WHEN 'FEB' THEN '02' WHEN 'MAR' THEN '03'
                    WHEN 'APR' THEN '04' WHEN 'MAY' THEN '05' WHEN 'JUN' THEN '06'
                    WHEN 'JUL' THEN '07' WHEN 'AUG' THEN '08' WHEN 'SEP' THEN '09'
                    WHEN 'OCT' THEN '10' WHEN 'NOV' THEN '11' WHEN 'DEC' THEN '12'
                END || '-' || substr(btrim(sold_at), 1, 2) ||
                substr(btrim(sold_at), 12),
                'timestamp'
            )
           THEN (
                substr(btrim(sold_at), 8, 4) || '-' ||
                CASE upper(substr(btrim(sold_at), 4, 3))
                    WHEN 'JAN' THEN '01' WHEN 'FEB' THEN '02' WHEN 'MAR' THEN '03'
                    WHEN 'APR' THEN '04' WHEN 'MAY' THEN '05' WHEN 'JUN' THEN '06'
                    WHEN 'JUL' THEN '07' WHEN 'AUG' THEN '08' WHEN 'SEP' THEN '09'
                    WHEN 'OCT' THEN '10' WHEN 'NOV' THEN '11' WHEN 'DEC' THEN '12'
                END || '-' || substr(btrim(sold_at), 1, 2) ||
                substr(btrim(sold_at), 12)
           )::timestamp
           WHEN btrim(sold_at) ~ '^[0-9]{2}/[0-9]{2}/[0-9]{4} [0-9]{2}:[0-9]{2}:[0-9]{2}$'
            AND pg_input_is_valid(
                substr(btrim(sold_at), 7, 4) || '-' ||
                substr(btrim(sold_at), 1, 2) || '-' ||
                substr(btrim(sold_at), 4, 2) ||
                substr(btrim(sold_at), 11),
                'timestamp'
            )
           THEN (
                substr(btrim(sold_at), 7, 4) || '-' ||
                substr(btrim(sold_at), 1, 2) || '-' ||
                substr(btrim(sold_at), 4, 2) ||
                substr(btrim(sold_at), 11)
           )::timestamp
       END AS clean_sold_at,
       upper(btrim(branch_code)) AS clean_branch_code,
       upper(btrim(product_code)) AS clean_product_code,
       NULLIF(upper(btrim(customer_id)), '') AS clean_customer_id,
       upper(btrim(txn_type)) AS clean_txn_type,
       CASE
           WHEN btrim(quantity) ~ '^[0-9]+$' THEN
               CASE WHEN btrim(quantity)::numeric BETWEEN 1 AND 2147483647
                    THEN btrim(quantity)::integer
               END
       END AS clean_quantity,
       CASE
           WHEN btrim(unit_price) ~* '^(PHP )?([0-9]+|[0-9]{1,3}(,[0-9]{3})+)(\.[0-9]{1,2})?$'
           THEN regexp_replace(regexp_replace(btrim(unit_price), '^PHP ', '', 'i'), ',', '', 'g')::numeric
       END AS clean_unit_price,
       CASE
           WHEN COALESCE(btrim(discount), '') = '' THEN 0::numeric
           WHEN btrim(discount) ~ '^([0-9]+|[0-9]{1,3}(,[0-9]{3})+)(\.[0-9]{1,2})?$'
           THEN replace(btrim(discount), ',', '')::numeric
       END AS clean_discount,
       CASE
           WHEN btrim(line_total) ~ '^([0-9]+|[0-9]{1,3}(,[0-9]{3})+)(\.[0-9]{1,2})?$'
           THEN replace(btrim(line_total), ',', '')::numeric
       END AS clean_line_amount,
       upper(btrim(payment_method)) AS clean_payment_method,
       CASE
           WHEN btrim(updated_at) ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}$'
            AND pg_input_is_valid(btrim(updated_at), 'timestamp')
           THEN btrim(updated_at)::timestamp
       END AS clean_updated_at
FROM sales_ranked
WHERE duplicate_rank = 1;

CREATE TEMP TABLE sales_validated ON COMMIT DROP AS
SELECT p.*,
       concat_ws('; ',
           CASE WHEN clean_receipt_no IS NULL THEN 'missing receipt_no' END,
           CASE WHEN clean_line_no IS NULL THEN 'line_no is not a positive integer' END,
           CASE WHEN clean_sold_at IS NULL THEN 'sold_at is missing or has an unsupported/invalid format' END,
           CASE WHEN NOT EXISTS (
               SELECT 1 FROM stg.stg_branches b
               WHERE upper(btrim(b.branch_code)) = p.clean_branch_code
           ) THEN 'branch_code does not match a source branch' END,
           CASE WHEN NOT EXISTS (
               SELECT 1 FROM stg.stg_products pr
               WHERE upper(btrim(pr.product_code)) = p.clean_product_code
           ) THEN 'product_code does not match a source product' END,
           CASE WHEN clean_txn_type IS NULL OR clean_txn_type NOT IN ('SALE', 'REFUND')
                THEN 'txn_type is not SALE or REFUND' END,
           CASE WHEN clean_quantity IS NULL THEN 'quantity is not a positive whole number' END,
           CASE WHEN clean_unit_price IS NULL OR clean_unit_price < 0
                THEN 'unit_price is not a nonnegative amount' END,
           CASE WHEN clean_discount IS NULL OR clean_discount < 0
                THEN 'discount is not a nonnegative amount' END,
           CASE WHEN clean_line_amount IS NULL OR clean_line_amount <= 0
                THEN 'line_total is not a positive amount' END,
           CASE WHEN clean_payment_method IS NULL
                   OR clean_payment_method NOT IN ('CASH', 'GCASH', 'CARD')
                THEN 'payment_method is not CASH, GCASH, or CARD' END,
           CASE WHEN clean_updated_at IS NULL THEN 'updated_at is not a valid timestamp' END,
           CASE WHEN clean_quantity IS NOT NULL
                  AND clean_unit_price IS NOT NULL
                  AND clean_discount IS NOT NULL
                  AND clean_line_amount IS NOT NULL
                  AND clean_line_amount <> clean_quantity * clean_unit_price - clean_discount
                THEN 'line_total does not equal quantity * unit_price - discount' END
       ) AS reject_reason
FROM sales_parsed p;

INSERT INTO rej.rejected_rows (batch_name, source_table, row_data, reason)
SELECT 'session_1_initial', 'src.sales', source_row, reject_reason
FROM sales_validated
WHERE reject_reason <> '';

INSERT INTO int.int_sales_clean (
    receipt_no, line_no, sold_at, branch_code, product_code, customer_id,
    txn_type, quantity, unit_price, discount_amount, line_amount,
    payment_method, source_updated_at, order_channel, source_row
)
SELECT clean_receipt_no, clean_line_no, clean_sold_at, clean_branch_code,
       clean_product_code, clean_customer_id, clean_txn_type, clean_quantity,
       clean_unit_price, clean_discount, clean_line_amount, clean_payment_method,
       clean_updated_at,
       NULLIF(btrim(source_row ->> 'order_channel'), ''),
       source_row
FROM sales_validated
WHERE reject_reason = '';

COMMIT;

SELECT 'source rows' AS metric, count(*) AS row_count FROM stg.stg_sales
UNION ALL
SELECT 'duplicate rows removed', count(*)
FROM audit.sales_duplicate_removals
WHERE batch_name = 'session_1_initial'
UNION ALL
SELECT 'rejected rows', count(*)
FROM rej.rejected_rows
WHERE batch_name = 'session_1_initial'
  AND source_table = 'src.sales'
UNION ALL
SELECT 'cleaned rows', count(*) FROM int.int_sales_clean
UNION ALL
SELECT 'reconciliation difference',
       (SELECT count(*) FROM stg.stg_sales)
       - (SELECT count(*) FROM audit.sales_duplicate_removals WHERE batch_name = 'session_1_initial')
       - (SELECT count(*) FROM rej.rejected_rows
          WHERE batch_name = 'session_1_initial' AND source_table = 'src.sales')
       - (SELECT count(*) FROM int.int_sales_clean);

SELECT cleaning_rule, rows_touched
FROM (
    SELECT removal_reason AS cleaning_rule, count(*) AS rows_touched
    FROM audit.sales_duplicate_removals
    WHERE batch_name = 'session_1_initial'
    GROUP BY removal_reason
    UNION ALL
    SELECT 'sale timestamp standardized',
           count(*)
    FROM int.int_sales_clean
    WHERE source_row ->> 'sold_at' !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}$'
    UNION ALL
    SELECT 'branch/product code trimmed or uppercased',
           count(*)
    FROM int.int_sales_clean
    WHERE source_row ->> 'branch_code' IS DISTINCT FROM branch_code
       OR source_row ->> 'product_code' IS DISTINCT FROM product_code
    UNION ALL
    SELECT 'transaction type uppercased',
           count(*)
    FROM int.int_sales_clean
    WHERE source_row ->> 'txn_type' IS DISTINCT FROM txn_type
    UNION ALL
    SELECT 'unit price currency/comma formatting removed',
           count(*)
    FROM int.int_sales_clean
    WHERE source_row ->> 'unit_price' ~* 'PHP|,'
    UNION ALL
    SELECT 'blank discount set to zero',
           count(*)
    FROM int.int_sales_clean
    WHERE COALESCE(source_row ->> 'discount', '') = ''
    UNION ALL
    SELECT 'rows rejected',
           count(*)
    FROM rej.rejected_rows
    WHERE batch_name = 'session_1_initial'
      AND source_table = 'src.sales'
) AS rule_counts
ORDER BY cleaning_rule;
