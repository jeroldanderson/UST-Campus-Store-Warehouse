-- SESSION 2, task 2: SCD Type 2 on product price               Lead: Data Architect + ETL Engineer
-- Run source/04_price_change_may15.sql. Prices changed and new products appeared.
-- The source keeps only the current price. Your warehouse must keep history:
--   keep the old price row, close it (valid_to, is_current), add the new row.
-- Then load the new sales with your watermark load.
--
-- Evidence: both rows of one changed product in mart.dim_product, and a query showing that
-- sales before the change point to the old row and sales after it point to the new row.

\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS audit;

CREATE TABLE IF NOT EXISTS audit.scd2_load_runs (
    run_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    loaded_at timestamptz NOT NULL DEFAULT now(),
    product_code text NOT NULL,
    old_price numeric(10,2),
    new_price numeric(10,2),
    effective_at timestamp
);

CREATE TEMP TABLE source_product_current ON COMMIT DROP AS
SELECT upper(btrim(product_code)) AS product_code,
       btrim(product_name) AS product_name,
       COALESCE(NULLIF(btrim(category), ''), 'Uncategorized') AS category,
       regexp_replace(
           regexp_replace(btrim(unit_price), '^PHP ', '', 'i'),
           ',', '', 'g'
       )::numeric(10,2) AS unit_price,
       upper(btrim(is_active)) AS is_active,
       updated_at::timestamp AS source_updated_at
FROM src.products;

CREATE TEMP TABLE scd_changes ON COMMIT DROP AS
WITH current_rows AS (
    SELECT *
    FROM source_product_current
    WHERE source_updated_at >= TIMESTAMP '2026-05-15 06:00:00'
),
new_versions AS (
    SELECT c.*,
           p.product_key,
           p.unit_price AS old_price
    FROM current_rows c
    JOIN mart.dim_product p
      ON p.product_code = c.product_code
     AND p.is_current
    WHERE p.unit_price IS DISTINCT FROM c.unit_price
)
SELECT *
FROM new_versions;

UPDATE mart.dim_product p
SET valid_to = c.source_updated_at,
    is_current = false
FROM scd_changes c
WHERE p.product_key = c.product_key
  AND p.is_current;

INSERT INTO audit.scd2_load_runs (
    product_code, old_price, new_price, effective_at
)
SELECT product_code, old_price, unit_price, source_updated_at
FROM scd_changes;

INSERT INTO mart.dim_product (
    product_code, product_name, category, unit_price,
    valid_from, valid_to, is_current
)
SELECT product_code, product_name, category, unit_price,
       source_updated_at, TIMESTAMP '9999-12-31', true
FROM source_product_current s
WHERE s.source_updated_at >= TIMESTAMP '2026-05-15 06:00:00'
  AND NOT EXISTS (
      SELECT 1
      FROM mart.dim_product p
      WHERE p.product_code = s.product_code
        AND p.valid_from = s.source_updated_at
        AND p.unit_price = s.unit_price
  )
ON CONFLICT (product_code, valid_from) DO UPDATE
SET product_name = EXCLUDED.product_name,
    category = EXCLUDED.category,
    unit_price = EXCLUDED.unit_price,
    valid_to = EXCLUDED.valid_to,
    is_current = EXCLUDED.is_current;

COMMIT;

SELECT product_code, old_price, new_price, effective_at
FROM audit.scd2_load_runs
ORDER BY run_id;

SELECT product_code, product_name, unit_price,
       valid_from, valid_to, is_current
FROM mart.dim_product
WHERE product_code IN ('CN-0001', 'CN-0012', 'BK-0003')
ORDER BY product_code, valid_from;
