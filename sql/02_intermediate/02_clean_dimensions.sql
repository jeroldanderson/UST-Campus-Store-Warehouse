-- SESSION 1, task 2: Cleaning rules for products, branches, customers
-- Normalize safe formatting problems, deduplicate identical records, and reject
-- invalid or conflicting dimension records instead of selecting values arbitrarily.
\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS int;
CREATE SCHEMA IF NOT EXISTS rej;
CREATE SCHEMA IF NOT EXISTS audit;

CREATE TABLE IF NOT EXISTS int.int_products_clean (
    product_code text PRIMARY KEY,
    product_name text NOT NULL,
    category text NOT NULL,
    unit_price numeric(10,2) NOT NULL,
    is_active text NOT NULL CHECK (is_active IN ('Y', 'N')),
    source_updated_at timestamp NOT NULL,
    source_row jsonb NOT NULL
);

CREATE TABLE IF NOT EXISTS int.int_branches_clean (
    branch_code text PRIMARY KEY,
    branch_name text NOT NULL,
    branch_type text NOT NULL CHECK (branch_type IN ('BOOKSTORE', 'CANTEEN')),
    building text,
    opened_on date NOT NULL,
    source_row jsonb NOT NULL
);

CREATE TABLE IF NOT EXISTS int.int_customers_clean (
    customer_id text PRIMARY KEY,
    customer_type text NOT NULL CHECK (customer_type IN ('STUDENT', 'STAFF')),
    student_id text,
    staff_no text,
    full_name text NOT NULL,
    registered_on date NOT NULL,
    source_row jsonb NOT NULL
);

CREATE TABLE IF NOT EXISTS audit.dimension_duplicate_removals (
    removal_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_name text NOT NULL,
    source_table text NOT NULL,
    source_key text,
    removal_reason text NOT NULL,
    row_data jsonb NOT NULL,
    removed_at timestamptz NOT NULL DEFAULT now()
);

TRUNCATE TABLE int.int_products_clean, int.int_branches_clean, int.int_customers_clean;
DELETE FROM rej.rejected_rows
WHERE batch_name = 'session_1_initial'
  AND source_table IN ('src.products', 'src.branches', 'src.customers');
DELETE FROM audit.dimension_duplicate_removals
WHERE batch_name = 'session_1_initial';

CREATE TEMP TABLE products_parsed ON COMMIT DROP AS
SELECT to_jsonb(p) AS source_row,
       upper(btrim(product_code)) AS clean_code,
       NULLIF(btrim(product_name), '') AS clean_name,
       COALESCE(NULLIF(btrim(category), ''), 'Uncategorized') AS clean_category,
       CASE
           WHEN btrim(unit_price) ~* '^(PHP )?([0-9]+|[0-9]{1,3}(,[0-9]{3})+)(\.[0-9]{1,2})?$'
            AND regexp_replace(regexp_replace(btrim(unit_price), '^PHP ', '', 'i'), ',', '', 'g')::numeric
                BETWEEN 0 AND 99999999.99
           THEN regexp_replace(regexp_replace(btrim(unit_price), '^PHP ', '', 'i'), ',', '', 'g')::numeric
       END AS clean_unit_price,
       upper(btrim(is_active)) AS clean_is_active,
       CASE
           WHEN pg_input_is_valid(btrim(updated_at), 'timestamp')
           THEN btrim(updated_at)::timestamp
       END AS clean_updated_at,
       concat_ws('; ',
           CASE WHEN upper(btrim(product_code)) IS NULL
                   OR upper(btrim(product_code)) !~ '^(BK|CN)-[0-9]{4}$'
                THEN 'product_code is not BK-/CN- plus four digits' END,
           CASE WHEN NULLIF(btrim(product_name), '') IS NULL THEN 'product_name is blank' END,
           CASE WHEN CASE
                        WHEN btrim(unit_price) ~* '^(PHP )?([0-9]+|[0-9]{1,3}(,[0-9]{3})+)(\.[0-9]{1,2})?$'
                        THEN regexp_replace(regexp_replace(btrim(unit_price), '^PHP ', '', 'i'), ',', '', 'g')::numeric
                    END IS NULL
                  OR CASE
                        WHEN btrim(unit_price) ~* '^(PHP )?([0-9]+|[0-9]{1,3}(,[0-9]{3})+)(\.[0-9]{1,2})?$'
                        THEN regexp_replace(regexp_replace(btrim(unit_price), '^PHP ', '', 'i'), ',', '', 'g')::numeric
                    END NOT BETWEEN 0 AND 99999999.99
                THEN 'unit_price is not a nonnegative amount within range' END,
           CASE WHEN upper(btrim(is_active)) IS NULL
                   OR upper(btrim(is_active)) NOT IN ('Y', 'N') THEN 'is_active is not Y or N' END,
           CASE WHEN pg_input_is_valid(btrim(updated_at), 'timestamp') IS NOT TRUE
                THEN 'updated_at is not a valid timestamp' END
       ) AS reject_reason
FROM stg.stg_products p;

CREATE TEMP TABLE products_ranked ON COMMIT DROP AS
WITH version_counts AS (
    SELECT clean_code,
           count(DISTINCT jsonb_build_array(
               clean_name, clean_category, clean_unit_price, clean_is_active, clean_updated_at
           )::text) AS version_count
    FROM products_parsed
    GROUP BY clean_code
)
SELECT p.*,
       v.version_count,
       row_number() OVER (PARTITION BY p.clean_code ORDER BY p.source_row::text) AS duplicate_rank
FROM products_parsed p
JOIN version_counts v ON v.clean_code IS NOT DISTINCT FROM p.clean_code;

CREATE TEMP TABLE branches_parsed ON COMMIT DROP AS
SELECT to_jsonb(b) AS source_row,
       upper(btrim(branch_code)) AS clean_code,
       NULLIF(btrim(branch_name), '') AS clean_name,
       upper(btrim(branch_type)) AS clean_type,
       NULLIF(btrim(building), '') AS clean_building,
       CASE WHEN pg_input_is_valid(btrim(opened_on), 'date') THEN btrim(opened_on)::date END AS clean_opened_on,
       concat_ws('; ',
           CASE WHEN NULLIF(btrim(branch_code), '') IS NULL THEN 'branch_code is blank' END,
           CASE WHEN NULLIF(btrim(branch_name), '') IS NULL THEN 'branch_name is blank' END,
           CASE WHEN upper(btrim(branch_type)) IS NULL
                   OR upper(btrim(branch_type)) NOT IN ('BOOKSTORE', 'CANTEEN')
                THEN 'branch_type is not BOOKSTORE or CANTEEN' END,
           CASE WHEN pg_input_is_valid(btrim(opened_on), 'date') IS NOT TRUE
                THEN 'opened_on is not a valid date' END
       ) AS reject_reason
FROM stg.stg_branches b;

CREATE TEMP TABLE branches_ranked ON COMMIT DROP AS
WITH version_counts AS (
    SELECT clean_code,
           count(DISTINCT jsonb_build_array(
               clean_name, clean_type, clean_building, clean_opened_on
           )::text) AS version_count
    FROM branches_parsed
    GROUP BY clean_code
)
SELECT b.*,
       v.version_count,
       row_number() OVER (PARTITION BY b.clean_code ORDER BY b.source_row::text) AS duplicate_rank
FROM branches_parsed b
JOIN version_counts v ON v.clean_code IS NOT DISTINCT FROM b.clean_code;

CREATE TEMP TABLE customers_parsed ON COMMIT DROP AS
SELECT to_jsonb(c) AS source_row,
       upper(btrim(customer_id)) AS clean_id,
       upper(btrim(customer_type)) AS clean_type,
       upper(btrim(id_number)) AS clean_id_number,
       NULLIF(btrim(full_name), '') AS clean_name,
       CASE WHEN pg_input_is_valid(btrim(registered_on), 'date') THEN btrim(registered_on)::date END AS clean_registered_on,
       concat_ws('; ',
           CASE WHEN upper(btrim(customer_id)) IS NULL
                   OR upper(btrim(customer_id)) !~ '^C[0-9]{4}$'
                THEN 'customer_id is not C plus four digits' END,
           CASE WHEN upper(btrim(customer_type)) IS NULL
                   OR upper(btrim(customer_type)) NOT IN ('STUDENT', 'STAFF')
                THEN 'customer_type is not STUDENT or STAFF' END,
           CASE WHEN upper(btrim(customer_type)) = 'STUDENT'
                  AND (upper(btrim(id_number)) IS NULL OR upper(btrim(id_number)) !~ '^S[0-9]{7}$')
                THEN 'student id_number is not S plus seven digits' END,
           CASE WHEN upper(btrim(customer_type)) = 'STAFF'
                  AND (upper(btrim(id_number)) IS NULL OR upper(btrim(id_number)) !~ '^EMP-[0-9]+$')
                THEN 'staff id_number is not EMP- plus digits' END,
           CASE WHEN NULLIF(btrim(full_name), '') IS NULL THEN 'full_name is blank' END,
           CASE WHEN pg_input_is_valid(btrim(registered_on), 'date') IS NOT TRUE
                THEN 'registered_on is not a valid date' END
       ) AS reject_reason
FROM stg.stg_customers c;

CREATE TEMP TABLE customers_ranked ON COMMIT DROP AS
WITH version_counts AS (
    SELECT clean_id,
           count(DISTINCT jsonb_build_array(
               clean_type, clean_id_number, clean_name, clean_registered_on
           )::text) AS version_count
    FROM customers_parsed
    GROUP BY clean_id
)
SELECT c.*,
       v.version_count,
       row_number() OVER (PARTITION BY c.clean_id ORDER BY c.source_row::text) AS duplicate_rank
FROM customers_parsed c
JOIN version_counts v ON v.clean_id IS NOT DISTINCT FROM c.clean_id;

INSERT INTO rej.rejected_rows (batch_name, source_table, row_data, reason)
SELECT 'session_1_initial', 'src.products', source_row,
       concat_ws('; ', NULLIF(reject_reason, ''),
           CASE WHEN version_count > 1 THEN 'conflicting rows share normalized product_code' END)
FROM products_ranked
WHERE reject_reason <> '' OR version_count > 1;

INSERT INTO rej.rejected_rows (batch_name, source_table, row_data, reason)
SELECT 'session_1_initial', 'src.branches', source_row,
       concat_ws('; ', NULLIF(reject_reason, ''),
           CASE WHEN version_count > 1 THEN 'conflicting rows share normalized branch_code' END)
FROM branches_ranked
WHERE reject_reason <> '' OR version_count > 1;

INSERT INTO rej.rejected_rows (batch_name, source_table, row_data, reason)
SELECT 'session_1_initial', 'src.customers', source_row,
       concat_ws('; ', NULLIF(reject_reason, ''),
           CASE WHEN version_count > 1 THEN 'conflicting rows share normalized customer_id' END)
FROM customers_ranked
WHERE reject_reason <> '' OR version_count > 1;

INSERT INTO audit.dimension_duplicate_removals
    (batch_name, source_table, source_key, removal_reason, row_data)
SELECT 'session_1_initial', 'src.products', clean_code, 'identical after safe normalization', source_row
FROM products_ranked
WHERE reject_reason = '' AND version_count = 1 AND duplicate_rank > 1
UNION ALL
SELECT 'session_1_initial', 'src.branches', clean_code, 'identical after safe normalization', source_row
FROM branches_ranked
WHERE reject_reason = '' AND version_count = 1 AND duplicate_rank > 1
UNION ALL
SELECT 'session_1_initial', 'src.customers', clean_id, 'identical after safe normalization', source_row
FROM customers_ranked
WHERE reject_reason = '' AND version_count = 1 AND duplicate_rank > 1;

INSERT INTO int.int_products_clean
    (product_code, product_name, category, unit_price, is_active, source_updated_at, source_row)
SELECT clean_code, clean_name, clean_category, clean_unit_price, clean_is_active,
       clean_updated_at, source_row
FROM products_ranked
WHERE reject_reason = '' AND version_count = 1 AND duplicate_rank = 1;

INSERT INTO int.int_branches_clean
    (branch_code, branch_name, branch_type, building, opened_on, source_row)
SELECT clean_code, clean_name, clean_type, clean_building, clean_opened_on, source_row
FROM branches_ranked
WHERE reject_reason = '' AND version_count = 1 AND duplicate_rank = 1;

INSERT INTO int.int_customers_clean
    (customer_id, customer_type, student_id, staff_no, full_name, registered_on, source_row)
SELECT clean_id, clean_type,
       CASE WHEN clean_type = 'STUDENT' THEN clean_id_number END,
       CASE WHEN clean_type = 'STAFF' THEN clean_id_number END,
       clean_name, clean_registered_on, source_row
FROM customers_ranked
WHERE reject_reason = '' AND version_count = 1 AND duplicate_rank = 1;

COMMIT;

SELECT source_table, source_rows, removed_duplicates, rejected_rows, clean_rows,
       source_rows - removed_duplicates - rejected_rows - clean_rows AS reconciliation_difference
FROM (
    SELECT 'src.products' AS source_table,
           (SELECT count(*) FROM stg.stg_products) AS source_rows,
           (SELECT count(*) FROM audit.dimension_duplicate_removals
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.products') AS removed_duplicates,
           (SELECT count(*) FROM rej.rejected_rows
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.products') AS rejected_rows,
           (SELECT count(*) FROM int.int_products_clean) AS clean_rows
    UNION ALL
    SELECT 'src.branches',
           (SELECT count(*) FROM stg.stg_branches),
           (SELECT count(*) FROM audit.dimension_duplicate_removals
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.branches'),
           (SELECT count(*) FROM rej.rejected_rows
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.branches'),
           (SELECT count(*) FROM int.int_branches_clean)
    UNION ALL
    SELECT 'src.customers',
           (SELECT count(*) FROM stg.stg_customers),
           (SELECT count(*) FROM audit.dimension_duplicate_removals
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.customers'),
           (SELECT count(*) FROM rej.rejected_rows
            WHERE batch_name = 'session_1_initial' AND source_table = 'src.customers'),
           (SELECT count(*) FROM int.int_customers_clean)
) AS dimension_totals
ORDER BY source_table;
