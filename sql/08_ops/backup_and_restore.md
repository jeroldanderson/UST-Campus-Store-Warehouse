# Session 3, task 3: Backup and recovery drill

Lead: Performance Tuner, with the ETL Engineer.

1. Write down the row count and net sales of `mart.fct_sales`.
2. Take a backup with `pg_dump`. Record the command, the file size and the time it took.
3. Break something on purpose: drop `mart.fct_sales`, or delete one month of rows.
4. Restore from your backup with `pg_restore` (or `psql` for a plain SQL dump). Time it.
5. Check the row count and net sales again. They must equal step 1.
6. Check what else the drop removed (views, security policies, grants) and bring those back too.

Put your commands in `backup.sh` and `restore.sh` in this folder so anyone in the group can run them.

**Evidence:** the commands, the two timings, the before and after totals, and what you had to fix after the restore.

## The files

| File | What it does |
|---|---|
| `backup.sh` | `pg_dump -Fc` of a database into a folder outside the repository, with the time and the size. |
| `restore.sh full` | Creates a new database and restores the whole backup into it, timed. Refuses to touch a database that exists. |
| `restore.sh table` | Restores only `mart.fct_sales` and its rows, timed. |
| `restore.sh attached` | Restores what was attached to `mart.fct_sales`: numbering, keys, indexes, row-level security, the policy, the net sales view and the summary table, timed. |
| `restore_checklist.sql` | Read-only checks: what is attached to the fact, its totals, net sales through the view and the summary table, and what the BKS-MAIN manager can see. |

## How we ran the drill

The drill runs on a copy, `campus_store_drill`, so the working `campus_store` is never broken. It starts
after Session 3 tasks 1 and 2.12 are in place, so the security policy and the summary table are part of
what has to come back.

```bash
export PGUSER=postgres PGHOST=localhost                        # macOS; skip if not needed
psql -d campus_store -f sql/08_ops/restore_checklist.sql        # A. the last good run
bash sql/08_ops/backup.sh campus_store ../backups               # B. back up (time, size)
bash sql/08_ops/restore.sh full campus_store_drill ../backups/<file>.dump   # C. full restore into the copy
psql -d campus_store_drill -f sql/08_ops/restore_checklist.sql  # D. the copy matches A
psql -d campus_store_drill -c "DROP TABLE mart.fct_sales CASCADE;"          # E. break it on purpose
psql -d campus_store_drill -f sql/08_ops/restore_checklist.sql  # F. what the drop removed
bash sql/08_ops/restore.sh table campus_store_drill ../backups/<file>.dump  # G. restore the table only
psql -d campus_store_drill -f sql/08_ops/restore_checklist.sql  # H. rows back, nothing attached
bash sql/08_ops/restore.sh attached campus_store_drill ../backups/<file>.dump  # I. restore what was attached
psql -d campus_store_drill -f sql/08_ops/restore_checklist.sql  # J. must match A
```

## Results

Drill run on December 8, 2026, on a laptop with PostgreSQL 18.4, on the copy `campus_store_drill`.

| Step | Command | Time | Result |
|---|---|---|---|
| B. Back up | `bash sql/08_ops/backup.sh campus_store ../backups` (`pg_dump -Fc`) | 0.327 s | `campus_store_20261208_172005.dump`, 1.0 MB |
| C. Full restore into a new database | `bash sql/08_ops/restore.sh full campus_store_drill <file>` | 0.361 s | Checklist D matches A exactly |
| E. Break it | `DROP TABLE mart.fct_sales CASCADE;` | | The drop also removed `mart.v_net_sales` and `mart.mv_daily_branch_net_sales` |
| G. Restore the table only | `bash sql/08_ops/restore.sh table campus_store_drill <file>` | 0.072 s | 9,359 rows back, nothing attached |
| I. Restore what was attached | `bash sql/08_ops/restore.sh attached campus_store_drill <file>` | 0.089 s | 21 items back; checklist J matches A |

What the checklist showed at each stage:

| Stage | Numbering / PK / unique / FKs / indexes | RLS / policies | Net sales view / summary | Fact rows | BKS-MAIN manager sees |
|---|---|---|---|---|---|
| A. Before (`campus_store`) | yes / 1 / 1 / 5 / 4 | on / 1 | yes / yes | 9,359 | 1,915 lines, 1 branch |
| F. After the drop | no / 0 / 0 / 0 / 0 | off / 0 | no / no | none | nothing |
| H. After the table-only restore | no / 0 / 0 / 0 / 0 | off / 0 | no / no | 9,359 | **9,359 lines, all 4 branches** |
| J. After restoring the attached parts | yes / 1 / 1 / 5 / 4 | on / 1 | yes / yes | 9,359 | 1,915 lines, 1 branch |

Totals before and after the restore are the same: 9,359 rows, SALE ₱1,557,703.80, REFUND ₱16,244.30,
net sales ₱1,541,459.50 through `mart.v_net_sales` and in the summary table, highest `sales_key` 18,523,
newest sale 2026-05-19 17:55:21.

**What we had to fix after the restore.** Restoring only the table brought back the rows and the grant to
`cs_branch_manager`, but not the sales_key numbering, the primary and unique keys, the 5 foreign keys, the
4 indexes, the row-level security switch, the policy, the net sales view or the summary table. In that state
the BKS-MAIN manager could read all 9,359 lines from all 4 branches. The `attached` step brought back those
21 items in 0.089 s. A restore is finished only when the checklist matches the last good run.
The manager roles were not in the backup (roles belong to the server); they already existed here. On a new
server, run `sql/07_security/01_row_level_security.sql` before restoring.
