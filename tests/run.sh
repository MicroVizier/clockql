#!/bin/sh
# Run from any directory with ./tests/run.sh. Each run owns a fresh MySQL instance.
set -eu
cd "$(dirname "$0")"

# Do not reuse a stale test volume if a previous run was interrupted and its PID recycled.
project="clockql-test-$(date +%s)-$$"
compose() {
    docker compose -f compose.yaml -p "$project" "$@"
}

# Exercise the same database grants as a regular ClockQL client, including stored routines.
clockql_client() {
    compose exec -T mysql bash -c '
        mysql --defaults-extra-file=<(printf "[client]\npassword=%s\n" "$MYSQL_PASSWORD") \
            --user="$MYSQL_USER" --batch --skip-column-names "$MYSQL_DATABASE" "$@"
    ' bash "$@"
}

# Only remove the volume and image owned by this test project.
trap 'compose down --volumes --rmi local' EXIT
trap 'exit 1' HUP INT TERM
# Keep the eight-hour baseline independent of the developer's environment.
export CLOCKQL_WEEKDAY_TARGET=
if ! compose up --build -d --wait; then
    compose logs mysql
    exit 1
fi
clockql_client < integration.sql

# Start with a fresh volume, then keep it through all invalid attempts and the corrected startup.
compose down --volumes
for invalid in 00:00:00 24:00:00 07:60:00 7:30:00; do
    export CLOCKQL_WEEKDAY_TARGET="$invalid"
    if compose up -d --wait --wait-timeout 30 >/dev/null 2>&1 ||
       ! compose logs mysql | grep -q 'CLOCKQL_WEEKDAY_TARGET must be between'; then
        echo "Unexpected validation result for $invalid" >&2
        compose logs mysql
        exit 1
    fi
done
echo "PASS Invalid settings are rejected before database initialization"

# If an earlier attempt initialized MySQL, the corrected target would never be applied.
export CLOCKQL_WEEKDAY_TARGET=06:45:00
compose up -d --wait
target=$(clockql_client -e "SELECT clockql.get_target_time('2024-01-08')")
if [ "$target" != "$CLOCKQL_WEEKDAY_TARGET" ]; then
    echo "Expected initial weekday target $CLOCKQL_WEEKDAY_TARGET, got $target" >&2
    exit 1
fi
echo "PASS Initial weekday target is $target"

# A later environment change must leave user edits in the existing volume intact.
clockql_client -e "UPDATE settings SET weekday_target = '07:15:00' WHERE id = 1"
export CLOCKQL_WEEKDAY_TARGET=08:30:00
compose up -d --wait
target=$(clockql_client -e "SELECT weekday_target FROM settings WHERE id = 1")
if [ "$target" != "07:15:00" ]; then
    echo "Expected stored weekday target 07:15:00, got $target" >&2
    exit 1
fi
echo "PASS Container replacement preserves the stored weekday target"
