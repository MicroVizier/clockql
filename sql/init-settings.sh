#!/usr/bin/env bash

# Run directly for validation before MySQL initialization. The MySQL entrypoint later sources
# this file with docker_process_sql available, after creating the schema.
(
    validate_weekday_target() {
        local target=$1
        [[ -z $target ]] && return 0
        if [[ $target =~ ^([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]$ && $target != 00:00:00 ]]; then
            return 0
        fi
        echo 'CLOCKQL_WEEKDAY_TARGET must be between 00:00:01 and 23:59:59 (HH:MM:SS).' >&2
        return 1
    }

    apply_settings() {
        # Leave SQL defaults intact for unset or empty overrides.
        docker_process_sql <<SQL
START TRANSACTION;
UPDATE clockql.settings
SET weekday_target = COALESCE(NULLIF('${CLOCKQL_WEEKDAY_TARGET:-}', ''), weekday_target)
WHERE id = 1;
COMMIT;
SQL
    }

    # Validate every override before passing any values to SQL.
    validate_weekday_target "${CLOCKQL_WEEKDAY_TARGET:-}" || exit 1
    if [[ ${BASH_SOURCE[0]} != "$0" ]]; then
        apply_settings
    fi
)
