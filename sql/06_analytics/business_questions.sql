-- SESSION 2, task 6: Analytical SQL                            Lead: Query Analyst
-- Answer the business questions in docs/01_business_questions.md.
-- Use ROLLUP or CUBE where a question asks for subtotals, and window functions where it asks
-- for a rank, a running total, a moving average or a change from the previous period.
-- Read net sales from your one governed metric (sql/03_marts/04_metric_net_sales.sql).
-- For every ROLLUP / CUBE answer, add a check that the subtotals add up to the grand total.
--
-- Performance Tuner: EXPLAIN (ANALYZE, BUFFERS) for one of these queries, before and after
-- one index or summary table. Say what changed in the plan.

\set ON_ERROR_STOP on

-- Q1: ROLLUP by branch type, branch, term
WITH q1 AS (
    SELECT COALESCE(b.branch_type, 'ALL') AS branch_type,
           COALESCE(b.branch_code, 'ALL') AS branch_code,
           COALESCE(t.term_code, 'ALL') AS term_code,
           sum(n.net_sales) AS net_sales
    FROM mart.v_net_sales n
    JOIN mart.dim_branch b USING (branch_key)
    JOIN shared.dim_term t USING (term_key)
    WHERE t.term_code <> 'NO_TERM'
    GROUP BY ROLLUP (b.branch_type, b.branch_code, t.term_code)
)
SELECT * FROM q1
ORDER BY branch_type, branch_code, term_code;

WITH q1_totals AS (
    SELECT COALESCE(b.branch_type, 'ALL') AS branch_type,
           COALESCE(b.branch_code, 'ALL') AS branch_code,
           COALESCE(t.term_code, 'ALL') AS term_code,
           sum(n.net_sales) AS net_sales
    FROM mart.v_net_sales n
    JOIN mart.dim_branch b USING (branch_key)
    JOIN shared.dim_term t USING (term_key)
    WHERE t.term_code <> 'NO_TERM'
    GROUP BY ROLLUP (b.branch_type, b.branch_code, t.term_code)
),
grand AS (
    SELECT net_sales FROM q1_totals
    WHERE branch_type = 'ALL' AND branch_code = 'ALL' AND term_code = 'ALL'
),
level_totals AS (
    SELECT sum(net_sales) AS subtotal
    FROM q1_totals
    WHERE branch_type <> 'ALL'
      AND branch_code = 'ALL'
      AND term_code = 'ALL'
)
SELECT grand.net_sales AS grand_total,
       level_totals.subtotal AS checked_grand_total,
       grand.net_sales = level_totals.subtotal AS q1_check_passes
FROM grand CROSS JOIN level_totals;

-- Q2: CUBE by product category and customer type
SELECT COALESCE(p.category, 'ALL') AS category,
       COALESCE(c.customer_type, 'ALL') AS customer_type,
       grouping(p.category) AS category_grouping,
       grouping(c.customer_type) AS customer_type_grouping,
       sum(n.net_sales) AS net_sales
FROM mart.v_net_sales n
JOIN mart.dim_product p USING (product_key)
JOIN mart.dim_customer c USING (customer_key)
GROUP BY CUBE (p.category, c.customer_type)
ORDER BY category, customer_type;

WITH q2 AS (
    SELECT COALESCE(p.category, 'ALL') AS category,
           COALESCE(c.customer_type, 'ALL') AS customer_type,
           sum(n.net_sales) AS net_sales
    FROM mart.v_net_sales n
    JOIN mart.dim_product p USING (product_key)
    JOIN mart.dim_customer c USING (customer_key)
    GROUP BY CUBE (p.category, c.customer_type)
)
SELECT net_sales AS grand_total
FROM q2
WHERE category = 'ALL' AND customer_type = 'ALL';

WITH q2 AS (
    SELECT COALESCE(p.category, 'ALL') AS category,
           COALESCE(c.customer_type, 'ALL') AS customer_type,
           sum(n.net_sales) AS net_sales
    FROM mart.v_net_sales n
    JOIN mart.dim_product p USING (product_key)
    JOIN mart.dim_customer c USING (customer_key)
    GROUP BY CUBE (p.category, c.customer_type)
),
grand AS (
    SELECT net_sales AS grand_total
    FROM q2
    WHERE category = 'ALL' AND customer_type = 'ALL'
),
category_subtotals AS (
    SELECT sum(net_sales) AS subtotal
    FROM q2
    WHERE category <> 'ALL' AND customer_type = 'ALL'
),
customer_subtotals AS (
    SELECT sum(net_sales) AS subtotal
    FROM q2
    WHERE category = 'ALL' AND customer_type <> 'ALL'
)
SELECT grand.grand_total,
       category_subtotals.subtotal AS category_subtotal_check,
       customer_subtotals.subtotal AS customer_subtotal_check,
       grand.grand_total = category_subtotals.subtotal
       AND grand.grand_total = customer_subtotals.subtotal AS q2_check_passes
FROM grand CROSS JOIN category_subtotals CROSS JOIN customer_subtotals;

-- Q3: top five products of each branch in each term
WITH product_sales AS (
    SELECT b.branch_code,
           t.term_code,
           p.product_code,
           p.product_name,
           sum(n.net_sales) AS net_sales
    FROM mart.v_net_sales n
    JOIN mart.dim_branch b USING (branch_key)
    JOIN shared.dim_term t USING (term_key)
    JOIN mart.dim_product p USING (product_key)
    WHERE t.term_code <> 'NO_TERM'
    GROUP BY b.branch_code, t.term_code, p.product_code, p.product_name
),
ranked AS (
    SELECT *,
           row_number() OVER (
               PARTITION BY branch_code, term_code
               ORDER BY net_sales DESC, product_code
           ) AS sales_rank
    FROM product_sales
)
SELECT branch_code, term_code, sales_rank,
       product_code, product_name, net_sales
FROM ranked
WHERE sales_rank <= 5
ORDER BY branch_code, term_code, sales_rank;

-- Q4: monthly LAG/change/running total and canteen 7-day moving average
WITH monthly AS (
    SELECT b.branch_key,
           b.branch_code,
           t.term_key,
           t.term_code,
           d.year_month,
           sum(n.net_sales) AS net_sales
    FROM mart.v_net_sales n
    JOIN mart.dim_branch b USING (branch_key)
    JOIN mart.fct_sales f USING (sales_key)
    JOIN shared.dim_date d ON d.date_key = f.date_key
    JOIN shared.dim_term t ON t.term_key = f.term_key
    GROUP BY b.branch_key, b.branch_code, t.term_key, t.term_code, d.year_month
),
monthly_windows AS (
    SELECT *,
           lag(net_sales) OVER (
               PARTITION BY branch_key, term_key
               ORDER BY year_month
           ) AS previous_month_sales,
           sum(net_sales) OVER (
               PARTITION BY branch_key, term_key
               ORDER BY year_month
               ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
           ) AS running_term_sales
    FROM monthly
)
SELECT branch_code, term_code, year_month, net_sales,
       previous_month_sales,
       net_sales - coalesce(previous_month_sales, 0) AS change_from_previous_month,
       running_term_sales
FROM monthly_windows
ORDER BY branch_code, term_code, year_month;

WITH daily_canteen AS (
    SELECT d.full_date,
           sum(n.net_sales) AS net_sales
    FROM mart.v_net_sales n
    JOIN mart.dim_branch b USING (branch_key)
    JOIN mart.fct_sales f USING (sales_key)
    JOIN shared.dim_date d ON d.date_key = f.date_key
    WHERE b.branch_type = 'CANTEEN'
    GROUP BY d.full_date
)
SELECT full_date,
       net_sales,
       avg(net_sales) OVER (
           ORDER BY full_date
           ROWS BETWEEN 6 PRECEDING AND CURRENT ROW
       ) AS seven_day_moving_average
FROM daily_canteen
ORDER BY full_date;

-- Q5a: canteen exam-week comparison
SELECT d.is_exam_week,
       count(DISTINCT d.full_date) AS selling_days,
       sum(n.net_sales) / count(DISTINCT d.full_date) AS average_daily_net_sales
FROM mart.v_net_sales n
JOIN mart.dim_branch b USING (branch_key)
JOIN mart.fct_sales f USING (sales_key)
JOIN shared.dim_date d ON d.date_key = f.date_key
WHERE b.branch_type = 'CANTEEN'
GROUP BY d.is_exam_week
ORDER BY d.is_exam_week;

-- Q5b: spend per registered buyer by college
SELECT c.college_code,
       c.college_name,
       sum(n.net_sales) AS net_sales,
       count(DISTINCT dc.customer_id) AS buyers,
       sum(n.net_sales) / count(DISTINCT dc.customer_id) AS net_sales_per_buyer
FROM mart.v_net_sales n
JOIN mart.dim_customer dc USING (customer_key)
JOIN shared.dim_student s ON s.student_id = dc.student_id
JOIN shared.dim_program p ON p.program_key = s.program_key
JOIN shared.dim_college c ON c.college_key = p.college_key
GROUP BY c.college_key, c.college_code, c.college_name
ORDER BY net_sales_per_buyer DESC;

-- Q6: Type 2 old/new price for changed products
WITH changed_products AS (
    SELECT product_code
    FROM mart.dim_product
    WHERE valid_from >= TIMESTAMP '2026-05-15 06:00:00'
       OR valid_to <= TIMESTAMP '2026-05-15 06:00:00'
    GROUP BY product_code
),
old_new AS (
    SELECT f.product_key,
           p.product_code,
           p.unit_price,
           CASE WHEN f.sold_at < TIMESTAMP '2026-05-15 06:00:00'
                THEN 'old_price' ELSE 'new_price' END AS price_period,
           f.quantity,
           n.net_sales
    FROM mart.fct_sales f
    JOIN mart.dim_product p USING (product_key)
    JOIN mart.v_net_sales n USING (sales_key)
    JOIN changed_products cp ON cp.product_code = p.product_code
)
SELECT product_code,
       price_period,
       sum(quantity) AS units,
       sum(net_sales) AS net_sales
FROM old_new
GROUP BY product_code, price_period
ORDER BY product_code, price_period;

CREATE INDEX IF NOT EXISTS idx_fct_sales_branch_date
    ON mart.fct_sales (branch_key, date_key);

CREATE INDEX IF NOT EXISTS idx_fct_sales_term_product
    ON mart.fct_sales (term_key, product_key);

\echo 'Q1 performance plan'
EXPLAIN (ANALYZE, BUFFERS)
SELECT b.branch_type, b.branch_code, t.term_code, sum(n.net_sales)
FROM mart.v_net_sales n
JOIN mart.dim_branch b USING (branch_key)
JOIN shared.dim_term t USING (term_key)
JOIN mart.fct_sales f USING (sales_key)
GROUP BY ROLLUP (b.branch_type, b.branch_code, t.term_code);
