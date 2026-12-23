FROM mysql:8.4

COPY LICENSE /usr/share/doc/clockql/LICENSE
COPY sql/create.sql /docker-entrypoint-initdb.d/01-clockql.sql

CMD ["mysqld", "--character-set-server=utf8mb4"]
