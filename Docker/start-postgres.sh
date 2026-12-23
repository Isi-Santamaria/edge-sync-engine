#!/bin/bash
set -eu

# Demo only. Wait for the permanent TCP listener and the tracking migration.
# Use local socket authentication for maintenance, never pass a password on argv.
(
    db=(psql -X -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB")
    until pg_isready -q -h 127.0.0.1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" &&
          [[ "$("${db[@]}" -Atc "SELECT to_regprocedure('public.prune_history()') IS NOT NULL")" == t ]]
    do
        sleep 10
    done
    while true; do
        "${db[@]}" -c 'CALL public.prune_history();' || echo 'History cleanup failed, will retry' >&2
        sleep 900
    done
) &

exec /usr/local/bin/docker-entrypoint.sh postgres
