# ClockQL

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

## Run locally with Docker Compose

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

## Install on an existing MySQL server

Use the MySQL command-line client and an account that can create a database, tables, views, triggers,
stored procedures, and functions. From the repository root, run the following command.

```sh
mysql -u root -p < sql/create.sql
```

The script creates the `clockql` database. Start with a fresh installation.
It does not migrate data from `overtime` or remove triggers from earlier versions of ClockQL.

## Usage

### Track working time

Call `clock_in()` to start a timer. Calling it again while the timer is running returns today's total,
including the open entry, without starting another timer.

```sql
CALL clockql.clock_in();
```

To finish, choose one of the following calls.

```sql
-- Finish now
CALL clockql.clock_out();

-- Alternatively, record an end time ten minutes from now
CALL clockql.clock_out_in('00:10:00');
```

`clock_out_in()` closes the entry immediately and includes the extra time in the total.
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

**Known limitation.** On MySQL 8.4.5, both previous-month views can truncate negative overtime values
to eight characters (for example, `-07:15:0` instead of `-07:15:00`). Use `daily_summary.overtime`
for calculations that require the full signed time value.

## Run integration tests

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
