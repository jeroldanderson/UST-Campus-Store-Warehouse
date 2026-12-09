\set ON_ERROR_STOP on
\pset pager off

-- Run from the repository root after sql/run_session_2.sql.

\echo '2.2 Change-log events applied and last LSN by run'
\echo 'Apply the same change log again; this should record zero new events.'
\i sql/05_cdc/02_change_log_load.sql
SELECT r.run_id, r.run_at, r.events_read,
       r.inserts_applied, r.updates_applied, r.deletes_applied, r.last_lsn
FROM audit.change_log_runs r
ORDER BY r.run_id;

\echo '2.2 Idempotency: the second application reads/applies nothing and saves the same LSN'
WITH latest_two AS (
    SELECT r.*,
           row_number() OVER (ORDER BY r.run_id DESC) AS reverse_run
    FROM audit.change_log_runs r
    ORDER BY r.run_id DESC
    LIMIT 2
),
latest AS (
    SELECT * FROM latest_two WHERE reverse_run = 1
),
previous AS (
    SELECT * FROM latest_two WHERE reverse_run = 2
)
SELECT previous.run_id AS first_application_run,
       latest.run_id AS second_application_run,
       latest.events_read AS second_run_events_read,
       latest.inserts_applied AS second_run_inserts,
       latest.updates_applied AS second_run_updates,
       latest.deletes_applied AS second_run_deletes,
       previous.last_lsn AS first_run_last_lsn,
       latest.last_lsn AS second_run_last_lsn,
       (previous.run_id IS NOT NULL
        AND latest.events_read = 0
        AND latest.inserts_applied = 0
        AND latest.updates_applied = 0
        AND latest.deletes_applied = 0
        AND latest.last_lsn = previous.last_lsn) AS rerun_is_noop
FROM latest
LEFT JOIN previous ON true;

\echo '2.2 Deleted keys are absent from the fact table'
SELECT d.receipt_no, d.line_no, d.deleted_lsn,
       EXISTS (
           SELECT 1
           FROM mart.fct_sales f
           WHERE f.receipt_no = d.receipt_no
             AND f.line_no = d.line_no
       ) AS deleted_row_still_present
FROM audit.deleted_sales d
ORDER BY d.deleted_lsn, d.receipt_no, d.line_no;
