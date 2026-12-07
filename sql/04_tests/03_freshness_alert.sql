-- SESSION 1, task 6: Check branch feed freshness against the required load date
\set ON_ERROR_STOP on

BEGIN;

CREATE TABLE IF NOT EXISTS audit.freshness_alerts (
    alert_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    batch_name text NOT NULL,
    checked_at timestamptz NOT NULL DEFAULT now(),
    branch_code text NOT NULL,
    load_date date NOT NULL,
    newest_sale_date date,
    days_since_newest integer NOT NULL,
    alert_message text NOT NULL
);

CREATE TEMP TABLE branch_freshness ON COMMIT DROP AS
SELECT b.branch_code,
       DATE '2026-05-01' AS load_date,
       max(f.sold_at::date) AS newest_sale_date,
       COALESCE(DATE '2026-05-01' - max(f.sold_at::date), 2147483647) AS days_since_newest
FROM mart.dim_branch b
LEFT JOIN mart.fct_sales f ON f.branch_key = b.branch_key
GROUP BY b.branch_code;

INSERT INTO audit.freshness_alerts
    (batch_name, branch_code, load_date, newest_sale_date, days_since_newest, alert_message)
SELECT 'session_1_initial',
       branch_code,
       load_date,
       newest_sale_date,
       days_since_newest,
       CASE
           WHEN newest_sale_date IS NULL
           THEN 'STALE: no sale found for this branch in the loaded data'
           ELSE format('STALE: newest sale is %s days before load date %s',
                       days_since_newest, load_date)
       END
FROM branch_freshness
WHERE newest_sale_date IS NULL OR days_since_newest > 2;

DO $$
DECLARE
    stale_branch record;
BEGIN
    FOR stale_branch IN
        SELECT branch_code, newest_sale_date, days_since_newest
        FROM branch_freshness
        WHERE newest_sale_date IS NULL OR days_since_newest > 2
        ORDER BY branch_code
    LOOP
        RAISE WARNING 'STALE branch feed: %; newest sale %, % days before the 2026-05-01 load date',
            stale_branch.branch_code,
            COALESCE(stale_branch.newest_sale_date::text, 'none'),
            stale_branch.days_since_newest;
    END LOOP;
END
$$;

SELECT branch_code, load_date, newest_sale_date, days_since_newest,
       CASE WHEN newest_sale_date IS NULL OR days_since_newest > 2 THEN 'STALE' ELSE 'FRESH' END AS status
FROM branch_freshness
ORDER BY branch_code;

SELECT branch_code, load_date, newest_sale_date, days_since_newest, alert_message, checked_at
FROM audit.freshness_alerts
WHERE batch_name = 'session_1_initial'
ORDER BY alert_id DESC
LIMIT 10;

COMMIT;
