\set ON_ERROR_STOP on
\pset pager off

-- Run from the repository root after sql/run_session_2.sql.

\echo '2.8 SQL layer inventory; also attach a repository-tree screenshot for the PDF'
SELECT table_schema AS warehouse_layer, table_name
FROM information_schema.tables
WHERE table_schema IN ('stg', 'int', 'mart')
  AND table_type IN ('BASE TABLE', 'VIEW', 'FOREIGN')
ORDER BY CASE table_schema WHEN 'stg' THEN 1 WHEN 'int' THEN 2 WHEN 'mart' THEN 3 END,
         table_name;
