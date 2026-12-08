-- SESSION 3, task 1: Row-level security                        Lead: Data Steward
-- Make a branch manager role that can read the mart but sees ONLY its own branch's sales.
-- Do it in PostgreSQL (CREATE ROLE, GRANT, ENABLE ROW LEVEL SECURITY, CREATE POLICY).
-- Make it work for any branch without writing a new policy for each one.
-- Test it by connecting AS that role (psql -U ..., or SET ROLE). A table owner or superuser
-- skips the policy, so a test as yourself proves nothing.
--
-- Evidence: the same count query run as the manager role and as the owner, with different results.
-- Optional, not graded here but part of Module 7: hide customer id numbers from the manager
-- role (column masking), and log who reads the fact table (audit logging).
--
-- How it works:
--   * cs_branch_manager is a group role. Every branch manager is a member of it.
--   * security.branch_manager_access says which branch each manager role runs.
--   * ONE policy on mart.fct_sales lets a member read only the rows of the branch listed for
--     current_user. A new manager needs one new role and one new row, never a new policy.
--   * mart.v_net_sales runs with the reader's rights (security_invoker = true, set in
--     sql/03_marts/04_metric_net_sales.sql and again below), so the policy also holds through the metric.
--   * Managers get no access to mart.dim_customer (customer ids stay hidden) or to the summary
--     table mart.mv_daily_branch_net_sales (row-level security does not apply to a materialized view).
--
-- Run it after Session 2, as the database owner:
--   psql -d campus_store -f sql/07_security/01_row_level_security.sql
-- Safe to run again. Roles belong to the whole PostgreSQL server, not to this database, so a
-- pg_dump backup does not include them; this file creates them if they are missing.
-- The manager roles are LOGIN roles with no password. To log in as one (demo, task 3.5), set a
-- password once in psql:  \password cs_mgr_bks_main
-- then:  psql -U cs_mgr_bks_main -h localhost -d campus_store

\set ON_ERROR_STOP on
\pset pager off

-- ------------------------------------------------------------------ roles
SELECT 'CREATE ROLE cs_branch_manager NOLOGIN'
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'cs_branch_manager') \gexec

SELECT 'CREATE ROLE cs_mgr_bks_main LOGIN IN ROLE cs_branch_manager'
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'cs_mgr_bks_main') \gexec

SELECT 'CREATE ROLE cs_mgr_cnt_tyk LOGIN IN ROLE cs_branch_manager'
WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'cs_mgr_cnt_tyk') \gexec

BEGIN;

-- ------------------------------------------------- which manager runs which branch
CREATE SCHEMA IF NOT EXISTS security;

CREATE TABLE IF NOT EXISTS security.branch_manager_access (
    role_name   name PRIMARY KEY,
    branch_key  integer NOT NULL REFERENCES mart.dim_branch (branch_key)
);

INSERT INTO security.branch_manager_access (role_name, branch_key)
SELECT v.role_name, b.branch_key
FROM (VALUES ('cs_mgr_bks_main', 'BKS-MAIN'),
             ('cs_mgr_cnt_tyk',  'CNT-TYK')) AS v (role_name, branch_code)
JOIN mart.dim_branch b ON b.branch_code = v.branch_code
ON CONFLICT (role_name) DO UPDATE SET branch_key = EXCLUDED.branch_key;

-- ------------------------------------------------------------------ grants
REVOKE ALL ON security.branch_manager_access FROM PUBLIC;

GRANT USAGE ON SCHEMA mart, shared, security TO cs_branch_manager;
GRANT SELECT ON mart.fct_sales,
                mart.v_net_sales,
                mart.dim_branch,
                mart.dim_product,
                shared.dim_date,
                shared.dim_term,
                security.branch_manager_access
TO cs_branch_manager;

-- ------------------------------------------------------------------ policy
ALTER VIEW mart.v_net_sales SET (security_invoker = true);
ALTER TABLE mart.fct_sales ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS branch_manager_own_branch ON mart.fct_sales;
CREATE POLICY branch_manager_own_branch
ON mart.fct_sales
FOR SELECT
TO cs_branch_manager
USING (
    branch_key IN (SELECT a.branch_key
                   FROM security.branch_manager_access a
                   WHERE a.role_name = current_user)
);

COMMIT;

-- ------------------------------------------------------------------ evidence 3.1
\echo '1. The roles'
SELECT r.rolname,
       r.rolcanlogin,
       r.rolsuper,
       r.rolbypassrls,
       coalesce((SELECT string_agg(g.rolname, ', ')
                 FROM pg_auth_members m
                 JOIN pg_roles g ON g.oid = m.roleid
                 WHERE m.member = r.oid), '') AS member_of
FROM pg_roles r
WHERE r.rolname IN ('cs_branch_manager', 'cs_mgr_bks_main', 'cs_mgr_cnt_tyk')
ORDER BY r.rolname;

\echo '2. Which branch each manager runs'
SELECT a.role_name, b.branch_code, b.branch_name
FROM security.branch_manager_access a
JOIN mart.dim_branch b USING (branch_key)
ORDER BY a.role_name;

\echo '3. The grants'
SELECT table_schema, table_name, privilege_type
FROM information_schema.role_table_grants
WHERE grantee = 'cs_branch_manager'
ORDER BY table_schema, table_name;

\echo '4. Not granted: customer ids and the summary table (both should be false)'
SELECT has_table_privilege('cs_mgr_bks_main', 'mart.dim_customer', 'SELECT') AS can_read_dim_customer,
       CASE WHEN to_regclass('mart.mv_daily_branch_net_sales') IS NOT NULL
            THEN has_table_privilege('cs_mgr_bks_main', 'mart.mv_daily_branch_net_sales', 'SELECT')
       END AS can_read_summary_table;

\echo '5. The policy, and row-level security switched on'
SELECT p.policyname, p.cmd, p.roles, p.qual,
       c.relrowsecurity AS rls_enabled
FROM pg_policies p
JOIN pg_class c ON c.oid = 'mart.fct_sales'::regclass
WHERE p.schemaname = 'mart' AND p.tablename = 'fct_sales';

\echo '6. The metric view runs with the reader''s rights'
SELECT c.relname, c.reloptions
FROM pg_class c
WHERE c.oid = 'mart.v_net_sales'::regclass;

\echo '7. Same query as the owner: every branch'
SELECT current_user AS database_role,
       b.branch_code,
       count(*)          AS sales_lines,
       sum(n.net_sales)  AS net_sales
FROM mart.v_net_sales n
JOIN mart.dim_branch b USING (branch_key)
GROUP BY b.branch_code
ORDER BY b.branch_code;

\echo '8. Same query as cs_mgr_bks_main: only BKS-MAIN'
SET ROLE cs_mgr_bks_main;
SELECT current_user AS database_role,
       b.branch_code,
       count(*)          AS sales_lines,
       sum(n.net_sales)  AS net_sales
FROM mart.v_net_sales n
JOIN mart.dim_branch b USING (branch_key)
GROUP BY b.branch_code
ORDER BY b.branch_code;
RESET ROLE;

\echo '9. Same query as cs_mgr_cnt_tyk: only CNT-TYK, with the same policy'
SET ROLE cs_mgr_cnt_tyk;
SELECT current_user AS database_role,
       b.branch_code,
       count(*)          AS sales_lines,
       sum(n.net_sales)  AS net_sales
FROM mart.v_net_sales n
JOIN mart.dim_branch b USING (branch_key)
GROUP BY b.branch_code
ORDER BY b.branch_code;
RESET ROLE;
