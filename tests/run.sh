#!/bin/sh
# Run from any directory with ./tests/run.sh. Each run owns a fresh MySQL instance.
set -eu
cd "$(dirname "$0")"

compose() {
    docker compose -f compose.yaml -p "clockql-test-$$" "$@"
}

# Exercise the same database grants as a regular ClockQL client, including stored routines.
clockql_client() {
    compose exec -T mysql bash -c '
        mysql --defaults-extra-file=<(printf "[client]\npassword=%s\n" "$MYSQL_PASSWORD") \
            --user="$MYSQL_USER" --batch --skip-column-names "$MYSQL_DATABASE" "$@"
    ' bash "$@"
}

# The generated image name is unique to this run, just like the container.
trap 'compose down --rmi local' EXIT
trap 'exit 1' HUP INT TERM
# Keep the eight-hour baseline independent of the developer's environment.
export CLOCKQL_WEEKDAY_TARGET=
if ! compose up --build -d --wait; then
    compose logs mysql
    exit 1
fi
clockql_client < integration.sql

# Substitute a marker for the entrypoint helper to prove invalid input never reaches SQL.
for invalid in 00:00:00 24:00:00 07:60:00 7:30:00; do
    if output=$(compose exec -T -e "CLOCKQL_WEEKDAY_TARGET=$invalid" mysql bash -c '
        docker_process_sql() { echo "unexpected SQL"; }
        source /docker-entrypoint-initdb.d/02-init-settings.sh
    ' 2>&1) || [ "$output" != "CLOCKQL_WEEKDAY_TARGET must be between 00:00:01 and 23:59:59 (HH:MM:SS)." ]; then
        echo "Unexpected validation result for $invalid: $output" >&2
        exit 1
    fi
done
echo "PASS Invalid settings are rejected before SQL execution"

# Recreating the container clears tmpfs, so the image must initialize the custom target itself.
export CLOCKQL_WEEKDAY_TARGET=06:45:00
compose up --force-recreate -d --wait
target=$(clockql_client -e "SELECT clockql.get_target_time('2024-01-08')")
if [ "$target" != "$CLOCKQL_WEEKDAY_TARGET" ]; then
    echo "Expected initial weekday target $CLOCKQL_WEEKDAY_TARGET, got $target" >&2
    exit 1
fi
echo "PASS Initial weekday target is $target"
