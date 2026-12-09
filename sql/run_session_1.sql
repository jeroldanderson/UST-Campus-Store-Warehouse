\set ON_ERROR_STOP on

\echo 'Session 1: initial load and data quality'
\i source/01_campus_store_source.sql
\i sql/00_setup/01_schemas.sql
\i sql/00_setup/02_star_schema.sql
\i sql/01_staging/01_stage_source.sql
\i sql/02_intermediate/01_clean_sales.sql
\i sql/02_intermediate/02_clean_dimensions.sql
\i sql/02_intermediate/03_clean_enrollment.sql
\i sql/03_marts/01_load_dimensions.sql
\i sql/03_marts/03_shared_dimensions.sql
\i sql/03_marts/02_load_fct_sales.sql
\i sql/04_tests/01_data_quality_tests.sql
\i sql/04_tests/02_audit_totals.sql
\i sql/04_tests/03_freshness_alert.sql
