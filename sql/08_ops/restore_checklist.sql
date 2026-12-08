-- SESSION 3, task 3: the restore checklist for the recovery drill.   Lead: Performance Tuner
-- A restore is finished when these checks match the last good run, not when the rows come back.
-- It checks mart.fct_sales and everything attached to it: keys, indexes, row-level security,
-- the net sales view, the summary table, and what a branch manager can see.
--
-- Run it before you break anything, after the break, and after each restore step:
--   psql -d campus_store_drill -f sql/08_ops/restore_checklist.sql
-- It only reads. It still runs when mart.fct_sales or the views are missing.

\set ON_ERROR_STOP on
\pset pager off

SELECT to_regclass('mart.fct_sales') IS NOT NULL                 AS fact_exists,
       to_regclass('mart.v_net_sales') IS NOT NULL               AS view_exists,
       to_regclass('mart.mv_daily_branch_net_sales') IS NOT NULL AS summary_exists,
       EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'cs_mgr_bks_main') AS manager_role_exists
\gset

\echo 'Part 1. What is attached to mart.fct_sales'
SELECT current_database() AS database_name,
       :'fact_exists'::boolean AS fact_table_exists,
       coalesce((SELECT pg_get_expr(d.adbin, d.adrelid) LIKE 'nextval%'
                 FROM pg_attrdef d
                 JOIN pg_attribute a ON a.attrelid = d.adrelid AND a.attnum = d.adnum
                 WHERE d.adrelid = to_regclass('mart.fct_sales')
                   AND a.attname = 'sales_key'), false)                    AS sales_key_numbering,
       (SELECT count(*) FROM pg_constraint
        WHERE conrelid = to_regclass('mart.fct_sales') AND contype = 'p') AS primary_keys,
       (SELECT count(*) FROM pg_constraint
        WHERE conrelid = to_regclass('mart.fct_sales') AND contype = 'u') AS unique_keys,
       (SELECT count(*) FROM pg_constraint
        WHERE conrelid = to_regclass('mart.fct_sales') AND contype = 'f') AS foreign_keys,
       (SELECT count(*) FROM pg_constraint
        WHERE conrelid = to_regclass('mart.fct_sales') AND contype = 'c') AS check_rules,
       (SELECT count(*) FROM pg_indexes
        WHERE schemaname = 'mart' AND tablename = 'fct_sales')            AS indexes,
       coalesce((SELECT relrowsecurity FROM pg_class
                 WHERE oid = to_regclass('mart.fct_sales')), false)       AS rls_enabled,
       (SELECT count(*) FROM pg_policies
        WHERE schemaname = 'mart' AND tablename = 'fct_sales')            AS policies,
       (SELECT count(*) FROM information_schema.role_table_grants
        WHERE table_schema = 'mart' AND table_name = 'fct_sales'
          AND grantee = 'cs_branch_manager')                              AS manager_grants,
       :'view_exists'::boolean AS net_sales_view_exists,
       coalesce((SELECT 'security_invoker=true' = ANY (reloptions) FROM pg_class
                 WHERE oid = to_regclass('mart.v_net_sales')), false)     AS view_uses_reader_rights,
       :'summary_exists'::boolean AS summary_table_exists;

\if :fact_exists
    \echo 'Part 2. Totals of the fact table'
    SELECT count(*)                                         AS fact_rows,
           sum(line_amount) FILTER (WHERE txn_type = 'SALE')   AS sale_pesos,
           sum(line_amount) FILTER (WHERE txn_type = 'REFUND') AS refund_pesos,
           max(sales_key)                                   AS highest_sales_key,
           max(sold_at)                                     AS newest_sale
    FROM mart.fct_sales;
\else
    \echo 'Part 2. mart.fct_sales is missing, so there are no totals.'
\endif

\if :view_exists
    \echo 'Part 3. Net sales read through the governed metric view'
    SELECT sum(net_sales) AS net_sales FROM mart.v_net_sales;
\else
    \echo 'Part 3. mart.v_net_sales is missing.'
\endif

\if :summary_exists
    \echo 'Part 4. Net sales in the summary table (must equal Part 3)'
    SELECT sum(net_sales) AS net_sales_in_summary FROM mart.mv_daily_branch_net_sales;
\else
    \echo 'Part 4. mart.mv_daily_branch_net_sales is missing.'
\endif

SELECT CASE WHEN :'fact_exists'::boolean AND :'manager_role_exists'::boolean
            THEN has_table_privilege('cs_mgr_bks_main', 'mart.fct_sales', 'SELECT')
            ELSE false
       END AS manager_can_read
\gset

\if :manager_can_read
    \echo 'Part 5. Rows the BKS-MAIN manager can see (must be fewer than the fact rows)'
    SET ROLE cs_mgr_bks_main;
    SELECT current_user AS database_role,
           count(*) AS visible_sales_lines,
           count(DISTINCT branch_key) AS visible_branches
    FROM mart.fct_sales;
    RESET ROLE;
\else
    \echo 'Part 5. The BKS-MAIN manager cannot read mart.fct_sales here, so there is nothing to test.'
\endif
