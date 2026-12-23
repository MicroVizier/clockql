#!/usr/bin/env bash
set -eo pipefail

validate_weekday_target() {
    local target=$1
    if [[ $target =~ ^([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]$ && $target != 00:00:00 ]]; then
        return 0
    fi
    echo 'CLOCKQL_WEEKDAY_TARGET must be between 00:00:01 and 23:59:59 (HH:MM:SS).' >&2
    return 1
}

# Mirror the MySQL entrypoint's option handling and data directory check before it writes any files.
if [[ ${1:-} == -* ]]; then
    set -- mysqld "$@"
fi
if [[ ${1:-} == mysqld && -n ${CLOCKQL_WEEKDAY_TARGET:-} ]]; then
    source /usr/local/bin/docker-entrypoint.sh
    if ! _mysql_want_help "$@"; then
        datadir=$(mysql_get_config datadir "$@")
        if [[ ! -d "$datadir/mysql" ]]; then
            validate_weekday_target "$CLOCKQL_WEEKDAY_TARGET"
        fi
    fi
fi

exec /usr/local/bin/docker-entrypoint.sh "$@"
