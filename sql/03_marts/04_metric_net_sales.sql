-- SESSION 2, task 7: One governed metric                       Lead: Query Analyst
-- Define "net sales" in ONE place (a view here, or a dbt metric / semantic model).
-- The business definition is in docs/01_business_questions.md.
-- Every analytical query must read net sales from this one place.
--
-- Evidence: the definition and one query showing the same number.

CREATE SCHEMA IF NOT EXISTS mart;

-- security_invoker = true: the view runs with the rights of whoever reads it, so the branch manager
-- policy on mart.fct_sales (sql/07_security/01_row_level_security.sql) also applies through this view.
-- Without it, the view would run with its owner's rights and show every branch.
CREATE OR REPLACE VIEW mart.v_net_sales WITH (security_invoker = true) AS
SELECT
    sales_key,
    receipt_no,
    line_no,
    date_key,
    term_key,
    branch_key,
    product_key,
    customer_key,
    txn_type,
    CASE
        WHEN txn_type = 'SALE' THEN line_amount
        WHEN txn_type = 'REFUND' THEN -line_amount
        ELSE 0::numeric(12,2)
    END AS net_sales
FROM mart.fct_sales;

SELECT sum(net_sales) AS total_net_sales
FROM mart.v_net_sales;
