\set ON_ERROR_STOP on

\echo 'Session 3: governance checks'
\i sql/07_security/01_row_level_security.sql
\i sql/08_ops/restore_checklist.sql

\echo 'Recovery drill commands are intentionally manual.'
\echo 'Follow sql/08_ops/backup_and_restore.md using the campus_store_drill copy.'
