-- SESSION 2, task 1b: CDC with a change log                    Lead: ETL Engineer
-- Run source/03_change_log_may08_to_14.sql. It creates src.sales_change_log.
-- These changes are NOT in src.sales. Apply the log to your warehouse:
--   I = insert,  U = update (the row holds the full new values),  D = delete (key only)
-- Think about: the order of events (lsn), a row changed more than once, an event that is
-- delivered twice, and what a delete should do to your fact table and to later reruns.
-- Save the last lsn you applied.
--
-- Evidence: events read, events applied by type, last lsn, one deleted row shown gone,
-- and proof that applying the same log a second time changes nothing.

\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS audit;

CREATE TABLE IF NOT EXISTS audit.change_log_control (
    pipeline_name text PRIMARY KEY,
    last_lsn bigint NOT NULL DEFAULT 0,
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS audit.deleted_sales (
    receipt_no text NOT NULL,
    line_no integer NOT NULL,
    deleted_lsn bigint NOT NULL,
    deleted_at timestamp,
    PRIMARY KEY (receipt_no, line_no)
);

CREATE TABLE IF NOT EXISTS audit.change_log_runs (
    run_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    run_at timestamptz NOT NULL DEFAULT now(),
    events_read bigint NOT NULL,
    inserts_applied bigint NOT NULL,
    updates_applied bigint NOT NULL,
    deletes_applied bigint NOT NULL,
    last_lsn bigint NOT NULL
);

INSERT INTO audit.change_log_control (pipeline_name)
VALUES ('sales_change_log')
ON CONFLICT (pipeline_name) DO NOTHING;

CREATE TEMP TABLE change_events ON COMMIT DROP AS
SELECT DISTINCT ON (lsn::bigint, op, receipt_no, line_no)
       lsn::bigint AS lsn,
       upper(op) AS op,
       committed_at::timestamp AS committed_at,
       NULLIF(btrim(receipt_no), '') AS receipt_no,
       CASE WHEN btrim(line_no) ~ '^[0-9]+$' THEN btrim(line_no)::integer END AS line_no,
       sold_at, branch_code, product_code, customer_id, txn_type,
       quantity, unit_price, discount, line_total, payment_method
FROM src.sales_change_log
ORDER BY lsn::bigint, op, receipt_no, line_no,
         committed_at::timestamp DESC;

CREATE TEMP TABLE new_change_events ON COMMIT DROP AS
WITH pending AS (
    SELECT e.*
    FROM change_events e
    JOIN audit.change_log_control c
      ON c.pipeline_name = 'sales_change_log'
    WHERE e.lsn > c.last_lsn
),
latest_per_key AS (
    SELECT *,
           row_number() OVER (
               PARTITION BY receipt_no, line_no
               ORDER BY lsn DESC
           ) AS key_rank
    FROM pending
)
SELECT lsn, op, committed_at, receipt_no, line_no,
       sold_at, branch_code, product_code, customer_id, txn_type,
       quantity, unit_price, discount, line_total, payment_method
FROM latest_per_key
WHERE key_rank = 1
ORDER BY lsn;

-- Reconcile the latest change-log state for every key on every run. This
-- prevents a later fact-table rebuild or rerun from restoring stale source
-- values while leaving the change-log LSN/control unchanged.
CREATE TEMP TABLE reconciled_change_events ON COMMIT DROP AS
WITH latest_per_key AS (
    SELECT *,
           row_number() OVER (
               PARTITION BY receipt_no, line_no
               ORDER BY lsn DESC
           ) AS key_rank
    FROM change_events
)
SELECT lsn, op, committed_at, receipt_no, line_no,
       sold_at, branch_code, product_code, customer_id, txn_type,
       quantity, unit_price, discount, line_total, payment_method
FROM latest_per_key
WHERE key_rank = 1
ORDER BY lsn;

CREATE TEMP TABLE change_event_stats ON COMMIT DROP AS
SELECT
    (SELECT count(*)
     FROM change_events e
     JOIN audit.change_log_control c
       ON c.pipeline_name = 'sales_change_log'
     WHERE e.lsn > c.last_lsn) AS events_read,
    count(*) FILTER (WHERE op = 'I') AS inserts,
    count(*) FILTER (WHERE op = 'U') AS updates,
    count(*) FILTER (WHERE op = 'D') AS deletes
FROM new_change_events;

INSERT INTO mart.fct_sales (
    receipt_no, line_no, date_key, term_key, branch_key, product_key,
    customer_key, txn_type, payment_method, quantity, unit_price,
    discount_amount, line_amount, sold_at, source_updated_at, order_channel
)
SELECT e.receipt_no,
       e.line_no,
       d.date_key,
       d.term_key,
       b.branch_key,
       p.product_key,
       COALESCE(c.customer_key, -1),
       upper(btrim(e.txn_type)),
       upper(btrim(e.payment_method)),
       btrim(e.quantity)::integer,
       replace(btrim(e.unit_price), ',', '')::numeric,
       CASE WHEN COALESCE(btrim(e.discount), '') = '' THEN 0
            ELSE replace(btrim(e.discount), ',', '')::numeric END,
       replace(btrim(e.line_total), ',', '')::numeric,
       e.sold_at::timestamp,
       e.committed_at,
       NULL
FROM reconciled_change_events e
JOIN shared.dim_date d ON d.full_date = e.sold_at::timestamp::date
JOIN mart.dim_branch b ON b.branch_code = upper(btrim(e.branch_code))
JOIN LATERAL (
    SELECT dp.product_key
    FROM mart.dim_product dp
    WHERE dp.product_code = upper(btrim(e.product_code))
      AND e.sold_at::timestamp >= dp.valid_from
      AND e.sold_at::timestamp < dp.valid_to
    LIMIT 1
) p ON true
LEFT JOIN mart.dim_customer c
  ON c.customer_id = NULLIF(upper(btrim(e.customer_id)), '')
WHERE e.op IN ('I', 'U')
  AND e.receipt_no IS NOT NULL
  AND e.line_no IS NOT NULL
  AND upper(e.txn_type) IN ('SALE', 'REFUND')
ON CONFLICT (receipt_no, line_no) DO UPDATE
SET date_key = EXCLUDED.date_key,
    term_key = EXCLUDED.term_key,
    branch_key = EXCLUDED.branch_key,
    product_key = EXCLUDED.product_key,
    customer_key = EXCLUDED.customer_key,
    txn_type = EXCLUDED.txn_type,
    payment_method = EXCLUDED.payment_method,
    quantity = EXCLUDED.quantity,
    unit_price = EXCLUDED.unit_price,
    discount_amount = EXCLUDED.discount_amount,
    line_amount = EXCLUDED.line_amount,
    sold_at = EXCLUDED.sold_at,
    source_updated_at = EXCLUDED.source_updated_at,
    order_channel = EXCLUDED.order_channel;

INSERT INTO audit.deleted_sales (
    receipt_no, line_no, deleted_lsn, deleted_at
)
SELECT receipt_no, line_no, lsn, committed_at
FROM reconciled_change_events
WHERE op = 'D'
ON CONFLICT (receipt_no, line_no) DO UPDATE
SET deleted_lsn = GREATEST(audit.deleted_sales.deleted_lsn, EXCLUDED.deleted_lsn),
    deleted_at = EXCLUDED.deleted_at;

DELETE FROM mart.fct_sales f
USING audit.deleted_sales d
WHERE f.receipt_no = d.receipt_no
  AND f.line_no = d.line_no;

UPDATE audit.change_log_control
SET last_lsn = (
        SELECT COALESCE(max(lsn), last_lsn)
        FROM new_change_events
    ),
    updated_at = now()
WHERE pipeline_name = 'sales_change_log';

INSERT INTO audit.change_log_runs (
    events_read, inserts_applied, updates_applied,
    deletes_applied, last_lsn
)
SELECT s.events_read,
       s.inserts,
       s.updates,
       s.deletes,
       c.last_lsn
FROM change_event_stats s
CROSS JOIN audit.change_log_control c
WHERE c.pipeline_name = 'sales_change_log';

COMMIT;

SELECT *
FROM audit.change_log_runs
ORDER BY run_id DESC
LIMIT 5;

SELECT receipt_no, line_no, deleted_lsn, deleted_at
FROM audit.deleted_sales
ORDER BY deleted_lsn, receipt_no, line_no;
