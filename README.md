<div align="center">

# <img src="assets/clockql.svg" alt="" width="32" height="32" align="middle"> ClockQL

**Time tracking in pure SQL.**

[![CI][ci-badge]][ci-workflow]
[![MySQL 8.4][mysql-badge]][mysql-manual]
[![MIT License][license-badge]](LICENSE)

[Docker Compose](#installation-with-docker-compose) ·
[MySQL](#installation-on-an-existing-mysql-server) ·
[Usage](#usage) ·
[Reports](#reports) ·
[Testing](#run-integration-tests)

</div>

Track working hours and calculate overtime directly in MySQL. ClockQL uses stored procedures to run a timer,
triggers to update daily totals, and views to report monthly hours. All of it lives in [one SQL script](sql/create.sql).

```sql
CALL clockql.clock_in();
-- When you finish working:
CALL clockql.clock_out();
```

ClockQL is designed for one person per database. All clients share the same timer and work history.
Use any MySQL client to [track time](#track-working-time), [enter hours manually](#record-time-manually),
or [run reports](#reports).

## Installation with Docker Compose

Install Docker with the Compose plugin. From the repository root, copy the [configuration template](.env.example)
once, unless you already have a local `.env` file.

```sh
cp .env.example .env
```

Set different, non-empty passwords for `MYSQL_PASSWORD` and `MYSQL_ROOT_PASSWORD` in `.env`.
Git ignores this file. Change `MYSQL_PORT` if port 3308 is already in use.

```sh
docker compose up -d --wait
docker compose exec mysql mysql -u clockql -p clockql
```

Enter `MYSQL_PASSWORD` when prompted. Check the server version, local time, and today's work target.

```sql
SELECT VERSION(), CURRENT_TIMESTAMP(), clockql.get_target_time(CURRENT_DATE());
```

For a desktop SQL client, connect to `127.0.0.1:3308` by default. Both the username and database are `clockql`.
The [Compose configuration](compose.yaml) uses MySQL 8.4, `utf8mb4`, and the `Europe/Prague` time zone.

### Stop and restart

Exit the MySQL client with `exit`. Run `docker compose down` to stop the service and keep the data.
Run `docker compose up -d --wait` to start it again.

MySQL initializes accounts and runs [sql/create.sql](sql/create.sql) only when the data volume is empty.
Editing passwords in `.env` or changing the SQL script has no effect on an existing database.

If startup fails, inspect `docker compose logs mysql`. A failed import may leave a partially initialized database.
**Only for disposable data**, run `docker compose down --volumes` to delete the project's database volume
before retrying a fresh installation.

## Installation on an existing MySQL server

Use the installation script for a fresh setup. It creates the `clockql` database if it does not exist
and does not perform schema migrations.

Use the MySQL command-line client and an account that can create a database, tables, views, triggers,
stored procedures, and functions. From the repository root, run the following command.

```sh
mysql -u root -p < sql/create.sql
```

## Usage

### Track working time

Call `clock_in()` to start a timer. Calling it again while the timer is running returns today's total,
including the open entry, without starting another timer.

```sql
CALL clockql.clock_in();
```

To finish now, call `clock_out()`.

```sql
CALL clockql.clock_out();
```

To finish ten minutes from now, use `clock_out_in()` instead.
It closes the entry immediately and includes the extra time in the total.

```sql
CALL clockql.clock_out_in('00:10:00');
```

The timer procedures return today's total as both `daily_duration` and decimal `daily_hours`.
For example, 90 minutes appears as `01:30:00` and `1.50`.

Keep each entry within one calendar day. If the end time is earlier than the start time,
ClockQL sets it to `23:59` on the start date. Record the remaining time on the next date separately.

### Record time manually

Provide a start time and either a duration or an end time. The default entry type is `job`.
Try this example on a fresh installation to check the overtime calculation.

```sql
INSERT INTO clockql.time_entry (work_date, start_time, end_time)
VALUES ('2024-01-09', '07:00', '17:00');

SELECT work_date, duration, target_time, overtime
FROM clockql.daily_summary
WHERE work_date = '2024-01-09';
```

| work_date  | duration | target_time | overtime |
| ---------- | -------- | ----------- | -------- |
| 2024-01-09 | 10:00:00 | 08:00:00    | 02:00:00 |

Use `holiday` for personal leave and `other` for appointments. All three entry types count toward daily totals.
Enter each day of leave separately.

```sql
INSERT INTO clockql.time_entry (entry_type, work_date, start_time, duration)
VALUES ('holiday', '2024-01-10', '08:00', '08:00');

INSERT INTO clockql.time_entry (entry_type, work_date, start_time, end_time, note)
VALUES ('other', '2024-01-11', '13:30', '14:15', 'Medical appointment');
```

### Work targets and public holidays

Weekdays have an eight-hour target. Weekends and dates in the `holiday` table have a zero target.
The installation script includes six example dates from 2017. Add your own public holidays
**before the first entry for each date**. Adding a holiday later leaves the stored daily target unchanged.

```sql
INSERT IGNORE INTO clockql.holiday (work_date, note)
VALUES ('2024-01-01', 'New Year');

SELECT clockql.get_target_time('2024-01-01');
```

Overtime is the difference between recorded time and the daily target. It can be negative.
On a zero-target day, recorded time appears in both `overtime` and `time_off`.
Days without entries do not automatically count as missed hours.

### Reports

```sql
-- Today's entries, including any running timer
SELECT *
FROM clockql.time_entry
WHERE work_date = CURRENT_DATE()
ORDER BY start_time;

-- Completed time by day
SELECT * FROM clockql.daily_summary ORDER BY work_date DESC;

-- Individual entries and totals for the previous calendar month
SELECT * FROM clockql.previous_month_report;
SELECT * FROM clockql.previous_month_summary;

-- Current month through yesterday
SELECT * FROM clockql.current_month_summary;
```

In `previous_month_report`, `duration` belongs to one entry and `daily_duration` repeats for every entry
on that date. Use the summary views for monthly totals to avoid counting the same day more than once.

All three views return `overtime` as a MySQL `TIME` value, preserving the sign and seconds (for example, `-07:15:37`).

## Run integration tests

[GitHub Actions][ci-workflow] runs the same integration tests on every push to `main`
and every pull request targeting `main`.

With Docker running and the Compose plugin installed, run this command from the repository root.

```sh
./tests/run.sh
```

The [test runner](tests/run.sh) loads the installation script into a temporary MySQL 8.4 container
with in-memory storage. The [integration tests](tests/integration.sql) cover timers, overtime, public holidays,
monthly reports, and recalculation after moving or deleting entries.

The tests use no host ports or existing database volumes and require no `.env` file.
The script prints the results, removes the container on exit and returns a nonzero status on failure.

## License

ClockQL is licensed under the [MIT License](LICENSE).

[ci-badge]: https://github.com/MicroVizier/clockql/actions/workflows/ci.yml/badge.svg
[ci-workflow]: https://github.com/MicroVizier/clockql/actions/workflows/ci.yml
[mysql-badge]: https://img.shields.io/badge/MySQL-8.4-4479A1?logo=mysql&logoColor=white
[mysql-manual]: https://dev.mysql.com/doc/refman/8.4/en/
[license-badge]: https://img.shields.io/github/license/MicroVizier/clockql
