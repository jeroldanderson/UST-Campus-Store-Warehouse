# Lineage: from source files to the net sales metric

Session 3, task 2 · Lead: Data Steward. There is no dashboard (it is optional), so the lineage ends at
the governed metric `mart.v_net_sales`, the summary table built from it, and the queries that read it.

```mermaid
flowchart LR
    SRC["source/01 to 06 .sql<br/>(the store's POS, products,<br/>branches, customers, calendar,<br/>enrollment extracts)"] --> S["src.* tables<br/>(read only)"]
    S -->|"01_staging/01_stage_source.sql"| STG["stg.stg_* tables<br/>(exact copies)"]
    STG -->|"02_intermediate/01_clean_sales.sql"| IS["int.int_sales_clean"]
    STG -->|"02_intermediate/02_clean_dimensions.sql"| ID["int.int_products_clean<br/>int.int_branches_clean<br/>int.int_customers_clean"]
    STG -->|"02_intermediate/03_clean_enrollment.sql"| IE["int.int_students_clean<br/>int.int_courses_clean<br/>int.int_enrollments_clean"]
    IS -->|"rows no rule can fix"| REJ["rej.rejected_rows"]
    ID --> REJ
    IE --> REJ
    ID -->|"03_marts/01_load_dimensions.sql"| DIM["mart.dim_branch<br/>mart.dim_product (Type 2)<br/>mart.dim_customer<br/>shared.dim_date, shared.dim_term"]
    IE -->|"03_marts/03_shared_dimensions.sql"| SH["shared.dim_student<br/>shared.dim_program<br/>shared.dim_college"]
    IS -->|"03_marts/02_load_fct_sales.sql<br/>key lookups"| F["mart.fct_sales"]
    DIM --> F
    CDC["source/02 to 06<br/>new and changed sales"] -->|"05_cdc/01 to 05<br/>watermark, change log,<br/>SCD 2, late data, backfill"| F
    F -->|"03_marts/04_metric_net_sales.sql"| M["mart.v_net_sales<br/>(governed metric)"]
    M -->|"06_analytics/02_q1_summary_table_plan.sql"| SUM["mart.mv_daily_branch_net_sales<br/>(summary table)"]
    M -->|"06_analytics/business_questions.sql"| Q["Q1 to Q6 answers"]
    F -.->|"07_security policy:<br/>branch managers see<br/>only their branch"| M
    STG -.-> AUD["audit.* load runs,<br/>watermarks, test results,<br/>freshness alerts"]
    F -.-> AUD
```

## What each arrow does

| From → to | Script | What it changes |
|---|---|---|
| source files → `src` | `source/01_campus_store_source.sql` (later `02` to `06`) | Loads the store's raw data as text, exactly as exported. Nobody edits `src` by hand. |
| `src` → `stg` | `sql/01_staging/01_stage_source.sql` | Copies each source table unchanged, so the counts match row for row (evidence 1.1). |
| `stg` → `int` | `sql/02_intermediate/01_clean_sales.sql`, `02_clean_dimensions.sql`, `03_clean_enrollment.sql` | Trims and upper-cases codes, reads every date format, removes exact duplicates (logged in `audit.*_duplicate_removals`), and checks each rule. |
| `int` → `rej` | the same three cleaning scripts | A row that no rule can fix goes to `rej.rejected_rows` with its reason and the whole source row. |
| `int` → dimensions | `sql/03_marts/01_load_dimensions.sql`, `03_shared_dimensions.sql` | Builds the branch, product, customer, date and term dimensions, and the shared student, program and college tables. `-1` rows for unknown customer and no term. |
| `int` + dimensions → `fct_sales` | `sql/03_marts/02_load_fct_sales.sql` | Looks up every surrogate key, the product row that was valid at the time of the sale (Type 2), and loads one row per receipt line. |
| new source files → `fct_sales` | `sql/05_cdc/01` to `05` | Watermark load, change-log load (deletes kept in `audit.deleted_sales`), price change (SCD Type 2), late sales and the new `order_channel` column, rerun and backfill. |
| `fct_sales` → `v_net_sales` | `sql/03_marts/04_metric_net_sales.sql` | Defines net sales once: SALE lines plus, REFUND lines minus. Runs with the reader's rights (`security_invoker`). |
| `v_net_sales` → summary | `sql/06_analytics/02_q1_summary_table_plan.sql` | One row per branch per day, refreshed after every load. Used for a fast Q1 (evidence 2.12). |
| `v_net_sales` → answers | `sql/06_analytics/business_questions.sql` | Q1 to Q6. Every query reads net sales from the view. |
| policy on `fct_sales` | `sql/07_security/01_row_level_security.sql` | A branch manager sees only the rows of their own branch, in the table and through the view. |

## One column from start to end: `line_total` → `line_amount` → net sales

| Step | Where | The value |
|---|---|---|
| 1. Source | `src.sales.line_total` | Text, as the POS exported it, sometimes with a thousands comma (`1,250.00`). |
| 2. Staging | `stg.stg_sales.line_total` | The same text, unchanged. |
| 3. Cleaning | `int.int_sales_clean.line_amount` | The comma is removed and the text becomes a number. It must be greater than 0 and equal `quantity × unit_price − discount`; if not, the row goes to `rej.rejected_rows` with the reason "line_total does not equal quantity * unit_price - discount". |
| 4. Fact | `mart.fct_sales.line_amount` | Loaded with its keys. Later changes from the change log update it; deleted lines are removed. |
| 5. Metric | `mart.v_net_sales.net_sales` | `line_amount` for a SALE, `−line_amount` for a REFUND. |
| 6. Answers | Q1 to Q6, and `mart.mv_daily_branch_net_sales.net_sales` | Summed by branch, term, product, customer type or day. |
