<div align="center">

# ClockQL

**Time tracking in pure SQL.**

[![CI][ci-badge]][ci-workflow]
[![MySQL 8.4][mysql-badge]][mysql-manual]
[![MIT License][license-badge]](LICENSE)

[Features](#features) ·
[Docker Compose](#installation-with-docker-compose) ·
[MySQL](#installation-on-an-existing-mysql-server) ·
[Configuration](#configuration) ·
[Usage](#usage) ·
[Reports](#reports) ·
[Testing](#run-integration-tests)

</div>

Track working hours and calculate overtime directly in MySQL. Each ClockQL database is designed for one person.
All clients share the same timer and work history. [One SQL script](sql/create.sql) sets up the timer,
automatic daily totals, and monthly reports.

![ClockQL demo showing a shift from 08:00 to 17:30 with 1 hour and 30 minutes of overtime](assets/clockql-demo.gif)

## Features

⏱️ **[Shared timer](#track-working-time)**<br>
Clock in from one MySQL client and clock out from another.

📝 **[Manual entries](#record-time-manually)**<br>
Log work, leave, or appointments with a start time and either a duration or an end time.

⚖️ **[Daily overtime](#work-targets-and-public-holidays)**<br>
Set a [weekday target](#weekday-target) and see how far above or below it you are.

🔄 **Automatic recalculation**<br>
Moving an entry recalculates both days’ totals. The destination date must already exist in `daily_summary`.

📊 **[Monthly reports](#reports)**<br>
Check this month’s totals through yesterday or review last month’s totals and individual entries.

## Installation with Docker Compose

Install Docker with the Compose plugin. The [Dockerfile](Dockerfile) packages the ClockQL installation
script in a MySQL 8.4 image. From the repository root, copy the [configuration template](.env.example)
unless you already have a local `.env` file.

```sh
cp .env.example .env
```

Set different, non-empty passwords for `MYSQL_PASSWORD` and `MYSQL_ROOT_PASSWORD` in `.env`.
Git ignores this file. Change `MYSQL_PORT` if port 3308 is already in use.
Check the [time zone](#time-zone) and [weekday target](#weekday-target) before starting MySQL.
The template uses `Europe/Prague` and an eight-hour workday.

```sh
docker compose up --build -d --wait
docker compose exec mysql mysql -u clockql -p clockql
```

Enter `MYSQL_PASSWORD` when prompted. Check the server version, local time, and today's work target.

```sql
SELECT VERSION(), CURRENT_TIMESTAMP(), clockql.get_target_time(CURRENT_DATE());
```

For a desktop SQL client, connect to `127.0.0.1:3308` by default. Both the username and database are `clockql`.
The [Compose configuration](compose.yaml) uses MySQL 8.4 and `utf8mb4`.

### Stop and restart

Exit the MySQL client with `exit`. Run `docker compose down` to stop the service and keep the data.
Run `docker compose up -d --wait` to start it again.

On an empty volume, [clockql-entrypoint.sh](clockql-entrypoint.sh) checks `CLOCKQL_WEEKDAY_TARGET` before
MySQL initializes its data directory. If validation fails, correct the value in `.env` and retry
`docker compose up -d --wait` with the same volume.

MySQL then initializes accounts and runs [sql/create.sql](sql/create.sql). Once the schema is ready,
[sql/init-settings.sh](sql/init-settings.sh) applies the weekday target in a separate transaction.
Rebuilding the image or changing passwords in `.env` leaves an existing database unchanged.

If startup fails, inspect `docker compose logs mysql`. A failed import may leave a partially initialized database.
**Only for disposable data**, run `docker compose down --volumes` to delete the project's database volume
before retrying a fresh installation.

### Transfer the image without a registry

After building the image, export it for another host with the same CPU architecture.

```sh
docker image save clockql:local | gzip > clockql.tar.gz
```

Transfer `clockql.tar.gz`, `compose.yaml`, and `.env.example` to the destination.
Load the image there and configure a local `.env` as described above.

```sh
docker image load -i clockql.tar.gz
docker compose up --no-build -d --wait
```

The archive contains the installation script. Database data stays in the source host's Docker volume.

## Installation on an existing MySQL server

Use the installation script for a fresh setup. It creates the `clockql` database if it does not exist
and does not perform schema migrations.

Use the MySQL command-line client and an account that can create a database, tables, views, triggers,
stored procedures, and functions. From the repository root, run the following command.

```sh
mysql -u root -p < sql/create.sql
```

## Configuration

Set these variables in `.env` or in the shell that runs Docker Compose. The defaults below apply when
a value is missing or empty. The [example file](.env.example) sets the time zone to `Europe/Prague`.

| Variable                 | Purpose                  | Default    | Required | Takes effect on         |
| ------------------------ | ------------------------ | ---------- | -------- | ----------------------- |
| `CLOCKQL_TZ`             | Container time zone      | `UTC`      | No       | Container creation      |
| `CLOCKQL_WEEKDAY_TARGET` | Workday duration         | `08:00:00` | No       | Database initialization |
| `MYSQL_PORT`             | Host port on `127.0.0.1` | `3308`     | No       | Container creation      |
| `MYSQL_PASSWORD`         | Password for `clockql`   | None       | Yes      | Database initialization |
| `MYSQL_ROOT_PASSWORD`    | Password for `root`      | None       | Yes      | Database initialization |

After changing the port or time zone, run `docker compose up -d --wait` to recreate the container.
Compose requires both passwords even when reusing an existing volume. To change a password or the
[weekday target](#weekday-target) in an existing database, update it directly in MySQL.

### Time zone

ClockQL uses the MySQL session clock for timers and report dates. Keep all clients in the same time zone.
With Docker Compose, set an IANA time zone in `.env`. Compose uses `UTC` if the value is missing or empty.

```dotenv
CLOCKQL_TZ=Europe/Prague
```

Stop any running timer before changing time zones. Run `docker compose up -d --wait` and reconnect.
Existing dates and times stay as recorded. On a standalone MySQL server, configure the server or each
client session directly. Check the local time with `SELECT CURRENT_TIMESTAMP(), @@session.time_zone;`.

### Weekday target

The default is eight hours per weekday. For a seven-and-a-half-hour day, set this in `.env` before
starting Docker Compose for the first time.

```dotenv
CLOCKQL_WEEKDAY_TARGET=07:30:00
```

Use `HH:MM:SS` from `00:00:01` to `23:59:59`. An empty or missing value uses the eight-hour default.
The image applies this setting only when initializing an empty data volume. Restarting or rebuilding
the container preserves the value stored in MySQL.

For an existing database or a standalone MySQL installation, run this from any MySQL client.

```sql
UPDATE clockql.settings SET weekday_target = '07:30:00' WHERE id = 1;
```

Use a duration greater than zero and less than 24 hours. All clients share this setting.
Each date keeps the target assigned when its first entry was recorded, even if you add more entries later.
Weekends and registered public holidays always return a zero target from `get_target_time()`.

If the settings row is missing, weekday lookups raise an error. Restore the row with your intended
target or run the `INSERT IGNORE INTO settings` statement from [sql/create.sql](sql/create.sql) for the default.

## Usage

### Track working time

Call `clock_in()` to start a timer. Calling it again on the same day while the timer is running returns today's total,
including the open entry, without starting another timer.

Only one timer can run across all dates and clients. If two clients try to insert an open entry
at the same time, one may receive a duplicate-key error for `single_active_timer`.

```sql
CALL clockql.clock_in();
```

To finish now, call `clock_out()`.

```sql
CALL clockql.clock_out();
```

To finish ten minutes from now, use `clock_out_in()` instead.
It closes the entry immediately and includes the extra time in the total.
If today's latest entry ends in the future, `clock_in()` raises an error and leaves all entries unchanged.
You can start another timer at the recorded end time or later.

```sql
CALL clockql.clock_out_in('00:10:00');
```

The timer procedures return the work date's total as both `daily_duration` and decimal `daily_hours`.
For example, 90 minutes appears as `01:30:00` and `1.50`.

### Close a forgotten timer

If a timer is still open from another date, `clock_in()`, `clock_out()`, and `clock_out_in()` raise an error
and leave it open. Check the original start and supply the actual end time on that date.

```sql
SELECT work_date, start_time FROM clockql.time_entry WHERE end_time IS NULL;
CALL clockql.clock_out_at('16:30:00');
```

`clock_out_at()` also works for today's timer. It requires an open timer and accepts an end time from the
start time through `24:00:00`, inclusive. It returns the total for the original work date.
For work across midnight, close the timer at `24:00:00` and record the next day's hours separately.

### Record time manually

Keep each entry within one calendar day. If a manually supplied end time is earlier than the start time,
ClockQL sets it to `23:59` on the start date.

Provide a start time and either a duration or an end time. The default entry type is `job`.
Try this example with the default eight-hour target to check the overtime calculation.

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

Weekdays use the [configured target](#weekday-target). Weekends and dates in the `holiday` table have a zero target.
A fresh installation leaves the `holiday` table empty. Add your own public holidays
**before the first entry for each date**. Adding a holiday later leaves the stored daily target unchanged.

```sql
INSERT IGNORE INTO clockql.holiday (work_date, note)
VALUES ('2024-01-01', 'New Year');

SELECT clockql.get_target_time('2024-01-01');
```

Overtime is the difference between recorded time and the daily target. It can be negative.
On a zero-target day, recorded time appears in both `overtime` and `time_off`.
Days without entries do not automatically count as missed hours.
Deleting or moving the last entry leaves the daily target available if you reuse that date.
Monthly totals include only dates with at least one completed entry.

### Reports

```sql
-- Today's entries, including any running timer
SELECT *
FROM clockql.time_entry
WHERE work_date = CURRENT_DATE()
ORDER BY start_time;

-- Completed time by day
SELECT * FROM clockql.daily_summary WHERE duration IS NOT NULL ORDER BY work_date DESC;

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

The [test runner](tests/run.sh) builds the ClockQL image and starts a temporary MySQL 8.4 container
with a dedicated test volume. It runs SQL checks as the `clockql` user with the same database grants as the
main Compose service. It checks default and custom targets, retries invalid settings on the same volume,
and verifies that replacing the container preserves a target edited in MySQL.
The [integration tests](tests/integration.sql) cover timers, overtime, public holidays,
monthly reports, and recalculation after moving or deleting entries.

The tests use no host ports or existing database volumes and require no `.env` file.
The script prints the results, removes the test container, volume and image on exit, and returns
a nonzero status on failure.

## License

ClockQL is licensed under the [MIT License](LICENSE).

[ci-badge]: https://github.com/MicroVizier/clockql/actions/workflows/ci.yml/badge.svg
[ci-workflow]: https://github.com/MicroVizier/clockql/actions/workflows/ci.yml
[mysql-badge]: https://img.shields.io/badge/MySQL-8.4-4479A1?logo=mysql&logoColor=white
[mysql-manual]: https://dev.mysql.com/doc/refman/8.4/en/
[license-badge]: https://img.shields.io/github/license/MicroVizier/clockql
