#!/usr/bin/env bash

# MySQL sources this after schema creation. Keep the SQL default unless an override was supplied.
if [[ -n ${CLOCKQL_WEEKDAY_TARGET:-} ]]; then
    # Encode the validated value as data so raw environment text never becomes SQL syntax.
    target_hex=$(printf '%s' "$CLOCKQL_WEEKDAY_TARGET" | od -An -tx1 | tr -d ' \n')
    docker_process_sql <<SQL
START TRANSACTION;
UPDATE clockql.settings
SET weekday_target = CAST(X'$target_hex' AS TIME)
WHERE id = 1;
COMMIT;
SQL
    unset target_hex
fi
