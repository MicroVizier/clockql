#!/bin/sh
# Run from any directory with ./tests/run.sh. Each run owns a fresh MySQL instance.
set -eu
cd "$(dirname "$0")"

compose() {
    docker compose -f compose.yaml -p "overtime-test-$$" "$@"
}

trap 'compose down' EXIT
trap 'exit 1' HUP INT TERM
if ! compose up -d --wait; then
    compose logs mysql
    exit 1
fi
compose exec -T mysql mysql -uroot --batch --skip-column-names overtime < integration.sql
