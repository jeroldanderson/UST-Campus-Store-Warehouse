-- SESSION 1, task 4: Reconcile sales rows and pesos from source to the mart
-- One query reports loaded, rejected, and duplicate rows/amounts separately.
\set ON_ERROR_STOP on

WITH source_totals AS (
    SELECT count(*) AS source_rows,
           count(*) FILTER (WHERE parsed_amount IS NULL) AS unparseable_source_amount_rows,
           COALESCE(sum(parsed_amount), 0) AS source_amount
    FROM (
        SELECT CASE
            WHEN btrim(line_total) ~ '^([0-9]+|[0-9]{1,3}(,[0-9]{3})+)(\.[0-9]{1,2})?$'
            THEN replace(btrim(line_total), ',', '')::numeric
        END AS parsed_amount
        FROM stg.stg_sales
    ) source_amounts
),
loaded_totals AS (
    SELECT count(*) AS loaded_rows,
           COALESCE(sum(line_amount), 0) AS warehouse_amount
    FROM mart.fct_sales
),
rejected_totals AS (
    SELECT count(*) AS rejected_rows,
           count(*) FILTER (
               WHERE row_data ->> 'line_total' !~ '^([0-9]+|[0-9]{1,3}(,[0-9]{3})+)(\.[0-9]{1,2})?$'
                  OR row_data ->> 'line_total' IS NULL
           ) AS unparseable_rejected_amount_rows,
           COALESCE(sum(
               CASE
                   WHEN row_data ->> 'line_total' ~ '^([0-9]+|[0-9]{1,3}(,[0-9]{3})+)(\.[0-9]{1,2})?$'
                   THEN replace(row_data ->> 'line_total', ',', '')::numeric
               END
           ), 0) AS rejected_amount
    FROM rej.rejected_rows
    WHERE batch_name = 'session_1_initial'
      AND source_table = 'src.sales'
),
duplicate_totals AS (
    SELECT count(*) AS duplicate_rows,
           count(*) FILTER (
               WHERE row_data ->> 'line_total' !~ '^([0-9]+|[0-9]{1,3}(,[0-9]{3})+)(\.[0-9]{1,2})?$'
                  OR row_data ->> 'line_total' IS NULL
           ) AS unparseable_duplicate_amount_rows,
           COALESCE(sum(
               CASE
                   WHEN row_data ->> 'line_total' ~ '^([0-9]+|[0-9]{1,3}(,[0-9]{3})+)(\.[0-9]{1,2})?$'
                   THEN replace(row_data ->> 'line_total', ',', '')::numeric
               END
           ), 0) AS duplicate_amount
    FROM audit.sales_duplicate_removals
    WHERE batch_name = 'session_1_initial'
),
totals AS (
    SELECT s.source_rows, l.loaded_rows, r.rejected_rows, d.duplicate_rows,
           s.source_rows - l.loaded_rows - r.rejected_rows - d.duplicate_rows AS row_difference,
           s.source_amount, l.warehouse_amount, r.rejected_amount, d.duplicate_amount,
           s.source_amount - l.warehouse_amount - r.rejected_amount - d.duplicate_amount AS amount_difference,
           s.unparseable_source_amount_rows,
           r.unparseable_rejected_amount_rows,
           d.unparseable_duplicate_amount_rows,
           (SELECT count(*) FROM int.int_sales_clean) AS clean_rows,
           (SELECT COALESCE(sum(line_amount), 0) FROM int.int_sales_clean) AS clean_amount
    FROM source_totals s
    CROSS JOIN loaded_totals l
    CROSS JOIN rejected_totals r
    CROSS JOIN duplicate_totals d
)
SELECT source_rows,
       clean_rows,
       loaded_rows,
       rejected_rows,
       duplicate_rows,
       row_difference,
       source_amount AS source_parseable_line_total,
       rejected_amount AS rejected_parseable_line_total,
       duplicate_amount AS removed_duplicate_line_total,
       warehouse_amount AS warehouse_line_amount,
       amount_difference AS amount_reconciliation_difference,
       clean_amount - warehouse_amount AS clean_to_fact_amount_difference,
       unparseable_source_amount_rows,
       unparseable_rejected_amount_rows,
       unparseable_duplicate_amount_rows
FROM totals;
