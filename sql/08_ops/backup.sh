#!/bin/bash
# SESSION 3, task 3: take a backup of the Campus Store database and time it.   Lead: Performance Tuner
#
# Usage, from the repository folder:
#   bash sql/08_ops/backup.sh                         # backs up campus_store into ../backups
#   bash sql/08_ops/backup.sh campus_store ../backups # the same, written out
#
# It uses pg_dump's custom format (-Fc), so pg_restore can bring back one table or the whole database.
# The file goes OUTSIDE the repository (*.dump files are never committed).
# Connection: set PGUSER / PGHOST once if you need them, for example on macOS:
#   export PGUSER=postgres PGHOST=localhost
# Roles are not inside a pg_dump file. They are re-created by sql/07_security/01_row_level_security.sql.

set -euo pipefail

DB="${1:-campus_store}"
DIR="${2:-../backups}"
mkdir -p "$DIR"
FILE="$DIR/${DB}_$(date +%Y%m%d_%H%M%S).dump"

echo "Backing up database $DB"
TIMEFORMAT="Backup time: %3R seconds"
time pg_dump -Fc -d "$DB" -f "$FILE"

echo "Backup file: $FILE"
echo "Backup size: $(du -h "$FILE" | cut -f1)"
