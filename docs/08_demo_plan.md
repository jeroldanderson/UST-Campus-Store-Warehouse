# Demo plan: the whole flow in 5 minutes (Session 3, task 5)

The demo is live in the lab: load a change, show a test catching a bad row, answer one question from the
net sales metric (the dashboard is optional), and log in as a branch manager. Every member must be able to
explain every step.

## Before the lab (10 minutes, on the demo laptop)

Build a demo copy, `campus_store_demo`, that has everything up to Session 2 **except the last change**
(the re-extract of 2026-03-17), so there is a real change left to load live.

```bash
export PGUSER=postgres PGHOST=localhost   # macOS; skip if not needed
createdb campus_store_demo
for f in \
    source/01_campus_store_source.sql sql/00_setup/01_schemas.sql sql/00_setup/02_star_schema.sql \
    sql/01_staging/01_stage_source.sql sql/02_intermediate/01_clean_sales.sql \
    sql/02_intermediate/02_clean_dimensions.sql sql/02_intermediate/03_clean_enrollment.sql \
    sql/03_marts/01_load_dimensions.sql sql/03_marts/03_shared_dimensions.sql sql/03_marts/02_load_fct_sales.sql \
    sql/04_tests/01_data_quality_tests.sql sql/04_tests/02_audit_totals.sql sql/04_tests/03_freshness_alert.sql \
    source/02_source_changes_to_may07.sql sql/01_staging/01_stage_source.sql \
    sql/02_intermediate/01_clean_sales.sql sql/05_cdc/01_watermark_load.sql \
    source/03_change_log_may08_to_14.sql sql/05_cdc/02_change_log_load.sql \
    source/04_price_change_may15.sql sql/05_cdc/03_scd2_product_price.sql \
    sql/01_staging/01_stage_source.sql sql/02_intermediate/01_clean_sales.sql sql/05_cdc/01_watermark_load.sql \
    source/05_late_sales_and_new_column_may19.sql sql/01_staging/01_stage_source.sql \
    sql/02_intermediate/01_clean_sales.sql sql/03_marts/02_load_fct_sales.sql \
    sql/05_cdc/04_late_data_and_new_column.sql \
    sql/03_marts/04_metric_net_sales.sql sql/06_analytics/02_q1_summary_table_plan.sql \
    sql/07_security/01_row_level_security.sql
do psql -q -d campus_store_demo -v ON_ERROR_STOP=1 -f "$f" > /dev/null || { echo "FAILED: $f"; break; }; done
```

It is ready when the loop ends with no `FAILED` line. To log in as a manager (step 4), set a password once:
`psql -d campus_store_demo -c "\password cs_mgr_bks_main"` (or run `\password cs_mgr_bks_main` inside psql).

## The 5 minutes

| Time | Who | What to run | What to say |
|---|---|---|---|
| 0:00–0:30 | Data Architect | Show the star schema (`docs/02_grain_and_star_schema.md`) | One row per item sold per receipt. Branch, product (Type 2 price), customer, date and term around it. |
| 0:30–2:00 | ETL Engineer | `psql -d campus_store_demo -c "SELECT count(*), sum(net_sales) FROM mart.v_net_sales n JOIN shared.dim_date d USING (date_key) WHERE d.full_date = '2026-03-17';"` then `psql -d campus_store_demo -f source/06_reextract_2026-03-17.sql` and `psql -d campus_store_demo -f sql/05_cdc/05_rerun_and_backfill.sql`, then the first query again | One branch's sales for March 17 were missing. The day is sent again and loaded: only that day changes, the other days stay the same. Load it a second time: nothing changes. |
| 2:00–3:00 | Data Steward | `psql -d campus_store_demo -c "SELECT source_table, reason, count(*) FROM rej.rejected_rows GROUP BY 1, 2 ORDER BY 3 DESC LIMIT 6;"` and `... -c "SELECT branch_code, days_since_newest, alert_message FROM audit.freshness_alerts;"` | A test caught these bad rows and kept them with a reason; nobody guessed a value. The freshness alert shows the branch that stopped sending data. |
| 3:00–4:00 | Query Analyst | `psql -d campus_store_demo -c "REFRESH MATERIALIZED VIEW mart.mv_daily_branch_net_sales;"` then the Q1 query from `sql/06_analytics/business_questions.sql` | Net sales is defined once, in `mart.v_net_sales`. Q1 gives net sales per branch type, branch and term with subtotals that add up to the grand total. |
| 4:00–5:00 | Performance Tuner | `psql -U cs_mgr_bks_main -h localhost -d campus_store_demo -c "SELECT b.branch_code, count(*), sum(n.net_sales) FROM mart.v_net_sales n JOIN mart.dim_branch b USING (branch_key) GROUP BY 1;"` | Logged in as the BKS-MAIN manager, the same query shows only BKS-MAIN. The owner sees all four branches. If the table is ever restored alone, the policy must come back too (our drill). |

If logging in with a password is not possible in the lab, use the same query after `SET ROLE cs_mgr_bks_main;`
inside psql, then `RESET ROLE;`.

## After the demo

`dropdb campus_store_demo`. The roles stay on the server; see the README, "Session 3 run", to remove them.
