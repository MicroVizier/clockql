FROM mysql:8.4

COPY LICENSE /usr/share/doc/clockql/LICENSE
COPY --chmod=0755 clockql-entrypoint.sh /usr/local/bin/clockql-entrypoint.sh
COPY sql/create.sql /docker-entrypoint-initdb.d/01-clockql.sql
# MySQL sources non-executable scripts so they can use its authenticated SQL helper.
COPY --chmod=0644 sql/init-settings.sh /docker-entrypoint-initdb.d/02-init-settings.sh

ENTRYPOINT ["clockql-entrypoint.sh"]
CMD ["mysqld", "--character-set-server=utf8mb4"]
