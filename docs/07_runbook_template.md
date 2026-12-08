# Runbook: Campus Store warehouse

Session 3, task 4 · Lead: ETL Engineer, with a row from every role. Run every command from the repository
folder. On a laptop that needs it, set the connection once: `export PGUSER=postgres PGHOST=localhost`.

| | |
|---|---|
| Database | `campus_store` on PostgreSQL (course standard 16; the scripts use nothing newer) |
| Repository | https://github.com/jeroldanderson/UST-Campus-Store-Warehouse |
| Owner of each part | ETL Engineer: loads and CDC (`sql/01` to `03`, `sql/05_cdc`) · Data Steward: tests, rejects, alert, security, lineage (`sql/04_tests`, `sql/07_security`) · Data Architect: star schema, shared tables, ADR · Query Analyst: net sales metric and Q1 to Q6 (`sql/06_analytics`) · Performance Tuner: plans, summary table, backup and restore (`sql/08_ops`) |

## 1. Load (first time)
Run the commands in the README, sections "Fresh-laptop Session 1 and Session 2 run" and "Session 3", in
order. Each file runs once. It worked when: `sql/04_tests/02_audit_totals.sql` shows source = loaded +
rejected + duplicates removed, in rows and in pesos, with every difference explained; every row of
`audit.dq_test_runs` has `passed = t`; and `psql -d campus_store -f sql/08_ops/restore_checklist.sql`
shows 9,359 fact rows and net sales 1,541,459.50 after all of Session 2.

## 2. Load new data (daily)
1. Note the watermark first: `SELECT * FROM audit.watermark_control;` (pipeline `sales`).
2. Run the new source file once, then the watermark load: `sql/01_staging/01_stage_source.sql`,
   `sql/02_intermediate/01_clean_sales.sql`, `sql/05_cdc/01_watermark_load.sql`.
3. A change log from the POS vendor goes through `sql/05_cdc/02_change_log_load.sql`. The last lsn it
   applied is kept in `audit.change_log_control`; deleted lines are kept in `audit.deleted_sales`.
4. Refresh the summary table: `psql -d campus_store -c "REFRESH MATERIALIZED VIEW mart.mv_daily_branch_net_sales;"`
5. Check the audit totals and the tests (section 1) before anyone reads the numbers.

## 3. Run again / backfill a day
`psql -d campus_store -f sql/05_cdc/05_rerun_and_backfill.sql`. It is safe to run twice: the fact load
updates a row that already exists (same `receipt_no`, `line_no`) instead of adding a second one, and a
line the change log deleted stays deleted because its key is in `audit.deleted_sales`. To backfill one
past day, run its re-extract file once (for example `source/06_reextract_2026-03-17.sql`), then the
script above, then refresh the summary table. Totals of every other day must not change.

## 4. Back up
`bash sql/08_ops/backup.sh campus_store ../backups`. The file goes outside the repository
(`*.dump` is never committed). Take one after every load that passed its tests, and before running any new
source file. Roles are not in the file; `sql/07_security/01_row_level_security.sql` re-creates them.

## 5. Restore
- Whole database lost: `bash sql/08_ops/restore.sh full campus_store <backup file>`.
- Only `mart.fct_sales` lost: `bash sql/08_ops/restore.sh table campus_store <backup file>`, then
  right after it `bash sql/08_ops/restore.sh attached campus_store <backup file>`. The first step brings
  back only the rows; a branch manager can see every branch until the second step restores the keys,
  indexes, security policy, net sales view and summary table.
- A restore is finished only when `sql/08_ops/restore_checklist.sql` matches the run before the break.
  Times from our drill are in `sql/08_ops/backup_and_restore.md`.

## 6. When a test fails or data is stale
The Data Steward looks first. Failing rows are in `audit.dq_test_failures`, rejected rows with their reason
in `rej.rejected_rows`, stale branches in `audit.freshness_alerts`. **Stop** (do not refresh the summary
table or answer questions) when a completeness, uniqueness or consistency test fails or the audit totals do
not balance; fix the rule with the ETL Engineer in a reviewed pull request, then rerun (section 3). Never
edit `src` by hand. **Continue** when only one branch is stale: load the others, and tell that branch's
manager and the store manager how many days it is behind. Post every stop in the group chat.
