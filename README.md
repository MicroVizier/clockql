# ClockQL

ClockQL tracks working hours and calculates overtime in MySQL using only SQL.

## Features

* Pure SQL code (MySQL compatible)
* Ready for GUI integration
* Supporting holidays (manual insertion)
* Total working time summary for the last or actual month
* Time category (job, holiday, other)
* Eight-hour workday target (built in)

## Run locally with Docker Compose

Install Docker with the Compose plugin. From the repository root, create your local configuration once.

```sh
cp .env.example .env
```

Set different, non-empty passwords for `MYSQL_PASSWORD` and `MYSQL_ROOT_PASSWORD` in `.env`.
Git ignores this file. Change `MYSQL_PORT` if port 3308 is already in use.

```sh
docker compose up -d --wait
docker compose exec mysql mysql -u clockql -p clockql
```

Enter `MYSQL_PASSWORD` when prompted. To check the installation, run the following query in the MySQL client.

```sql
SELECT VERSION(), CURRENT_TIMESTAMP(), get_target_time(CURRENT_DATE());
```

For a desktop SQL client, connect to `127.0.0.1:3308` with username and database `clockql`.
MySQL 8.4 uses `utf8mb4` and the container's local time zone is `Europe/Prague`.

### Stop and restart

Exit the MySQL client with `exit`. Run `docker compose down` to stop the service and keep the data.
Run `docker compose up -d --wait` to start it again.

MySQL initializes accounts and runs [sql/create.sql](sql/create.sql) only when the data volume is empty.
Editing passwords in `.env` or changing the SQL script has no effect on an existing database.

If startup fails, inspect `docker compose logs mysql`. A failed import may leave a partially initialized database.
**Only for disposable data**, run `docker compose down --volumes` to delete the project's database volume
before retrying a fresh installation.

## Run integration tests

With Docker running and the Compose plugin installed, run this command from the repository root.

```sh
./tests/run.sh
```

Each run loads [sql/create.sql](sql/create.sql) into a temporary MySQL 8.4 container with in-memory storage.
The tests use no host ports or existing database volumes and require no `.env` file.
The script prints the results, removes the container on exit and returns a nonzero status on failure.

## Install on an existing MySQL server

Use a fresh `clockql` database. The script does not migrate earlier schemas or remove triggers with old names.
From the repository root, use a MySQL account with permission to create the database and its objects.

```sh
mysql -u root -p < sql/create.sql
```

## Usage

### Track working time

Start a timer or check today's total if a timer is already running.

```sql
CALL clockql.clock_in();
```

Stop the timer and return today's total.

```sql
CALL clockql.clock_out();
```

To include another ten minutes, use this call instead of `clock_out()`.
It records the future end time immediately.

```sql
CALL clockql.clock_out_in('00:10:00');
```

### Reports

```sql
-- Today's entries
SELECT * FROM clockql.time_entry WHERE work_date = CURRENT_DATE() ORDER BY start_time;

-- Entries and totals for the previous month
SELECT * FROM clockql.previous_month_report;
SELECT * FROM clockql.previous_month_summary;

-- Current month through yesterday
SELECT * FROM clockql.current_month_summary;
```

### Example of manually entering 8 hours job that started at 7 o'clock.
```sql
insert into clockql.time_entry (work_date, start_time, duration)
values ('2017-05-02', '07:00', '08:00');
```
    
### Example of manually entering of one day leave (multi-day range cannot be entered).
```sql
insert into clockql.time_entry (entry_type, work_date, start_time, duration)
values ('holiday', '2017-06-14', '08:00', '08:00');
```

### A visit to a doctor.
```sql
insert into clockql.time_entry (entry_type, work_date, start_time, end_time, note)
values ('other', '2017-07-18', '13:38', '15:04', 'Doctor visit');
```
    
### How to insert day off (national holiday).
```sql
insert ignore into clockql.holiday (work_date) values ('2017-07-05'),('2017-07-06'),('2017-09-28');
```

## License

ClockQL is licensed under the [MIT License](LICENSE).
