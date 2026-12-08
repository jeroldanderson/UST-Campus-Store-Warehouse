#!/bin/bash
# SESSION 3, task 3: restore the Campus Store database from a backup and time it.   Lead: Performance Tuner
#
# Usage, from the repository folder:
#   bash sql/08_ops/restore.sh full  <database> <backup file>
#       The whole database was lost. Creates <database> and restores everything into it.
#       It refuses to run if <database> already exists, so it never overwrites live data.
#
#   bash sql/08_ops/restore.sh table <database> <backup file>
#       Only mart.fct_sales was lost. Restores the table and its rows, and nothing else.
#       It refuses to run if mart.fct_sales still exists.
#       WARNING: after this step alone the table has no keys, no indexes and no row-level security,
#       so a branch manager can see every branch. Run the next mode right after it.
#
#   bash sql/08_ops/restore.sh attached <database> <backup file>
#       Restores what was attached to mart.fct_sales: the sales_key numbering, keys, indexes,
#       row-level security, the policy, the net sales view and the summary table.
#
# Afterwards, ALWAYS run the checklist and compare it with the run before the break:
#   psql -d <database> -f sql/08_ops/restore_checklist.sql
# Connection: set PGUSER / PGHOST once if you need them, for example: export PGUSER=postgres PGHOST=localhost
# The roles (cs_branch_manager and the managers) must exist on the server before a restore,
# because the policy and the grants name them. Create them with sql/07_security/01_row_level_security.sql
# on a new server.

set -euo pipefail

MODE="${1:-}"
DB="${2:-}"
FILE="${3:-}"
if [ -z "$MODE" ] || [ -z "$DB" ] || [ -z "$FILE" ]; then
    echo "Usage: bash sql/08_ops/restore.sh full|table|attached <database> <backup file>"
    exit 1
fi
if [ ! -f "$FILE" ]; then
    echo "STOP: backup file $FILE not found."
    exit 1
fi

db_exists() {
    psql -d postgres -Atc "SELECT 1 FROM pg_database WHERE datname = '$DB'" | grep -q 1
}

TIMEFORMAT="Restore time: %3R seconds"

case "$MODE" in
full)
    if db_exists; then
        echo "STOP: database $DB already exists. A full restore goes into a new, empty database."
        exit 1
    fi
    echo "Full restore of $FILE into a new database $DB"
    time { createdb "$DB" && pg_restore -d "$DB" "$FILE"; }
    ;;
table|attached)
    if ! db_exists; then
        echo "STOP: database $DB does not exist. Use: restore.sh full $DB $FILE"
        exit 1
    fi
    FACT="$(psql -d "$DB" -Atc "SELECT to_regclass('mart.fct_sales') IS NOT NULL")"
    if [ "$MODE" = "table" ]; then
        if [ "$FACT" = "t" ]; then
            echo "STOP: mart.fct_sales still exists in $DB. This mode is for a lost table."
            exit 1
        fi
        echo "Step 1: restore mart.fct_sales and its rows only"
        TIMEFORMAT="Step 1 time: %3R seconds"
        time pg_restore -d "$DB" -n mart -t fct_sales "$FILE"
        echo "Not finished: run the checklist, then: bash sql/08_ops/restore.sh attached $DB $FILE"
        exit 0
    fi
    if [ "$FACT" != "t" ]; then
        echo "STOP: mart.fct_sales is missing in $DB. Run: restore.sh table $DB $FILE first."
        exit 1
    fi
    if [ "$(psql -d "$DB" -Atc "SELECT count(*) FROM pg_constraint WHERE conrelid = 'mart.fct_sales'::regclass AND contype = 'p'")" != "0" ]; then
        echo "STOP: mart.fct_sales already has its primary key, so its attached parts are already there."
        exit 1
    fi
    LIST="$(mktemp)"
    # Everything in the backup that belongs to the fact table, its view and its summary table,
    # except the table itself and its rows (the table mode brought those back).
    pg_restore -l "$FILE" \
        | grep -E "fct_sales|v_net_sales|mv_daily_branch_net_sales" \
        | grep -vE " TABLE (DATA )?mart fct_sales " > "$LIST"
    echo "Step 2: restore what was attached to mart.fct_sales ($(wc -l < "$LIST" | tr -d ' ') items)"
    sed 's/^[0-9]*; [0-9]* [0-9]* /  /' "$LIST"
    TIMEFORMAT="Step 2 time: %3R seconds"
    time pg_restore -d "$DB" -L "$LIST" "$FILE"
    rm -f "$LIST"
    ;;
*)
    echo "Usage: bash sql/08_ops/restore.sh full|table|attached <database> <backup file>"
    exit 1
    ;;
esac

echo "Done. Now run: psql -d $DB -f sql/08_ops/restore_checklist.sql"
