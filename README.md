# Overtime

Record and track working time with overtime by MySQL. 
Ideal solution for SQL enthusiasts who need to easily report time spent on a project.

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
docker compose exec mysql mysql -u overtime -p overtime
```

Enter `MYSQL_PASSWORD` when prompted. To check the installation, run the following query in the MySQL client.

```sql
SELECT VERSION(), CURRENT_TIMESTAMP(), time_target(CURRENT_DATE());
```

For a desktop SQL client, connect to `127.0.0.1:3308` with username and database `overtime`.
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

From the repository root, use a MySQL account with permission to create the database and its objects.

```sh
mysql -u root -p < sql/create.sql
```

## Usage

### Run time tracking (if not running) and return working time per today.
```CALL overtime.run();```

### Stop time tracking and return working time per today.
```CALL overtime.pause();```

### Stop my job and add extra 10 min.
```CALL overtime.pausePlus('0:10');```

### Today report.
```SELECT * FROM overtime.log where dt = CURRENT_DATE() order by `start`;```

### Last month track.
```SELECT * FROM overtime.report_last_month;```

### Summary for last month.
```SELECT * FROM overtime.sum_last_month;```

### Summary for this month up to yesterday.
```SELECT * FROM overtime.sum_this_month;```

### Example of manually entering 8 hours job that started at 7 o'clock.
```insert into overtime.log (dt, `start`, total) values ('2017-05-02', '07:00', '08:00');```
    
### Example of manually entering of one day leave (multi-day range cannot be entered).
```insert into overtime.log (`type`, dt, `start`, total) values ('holiday', '2017-06-14', '08:00', '08:00');```

### A visit to a doctor.
```sql
insert into overtime.log (`type`, dt, `start`, `end`, note)
values ('other', '2017-07-18', '13:38', '15:04', 'Doctor visit');
```
    
### How to insert day off (national holiday).
```insert ignore freeday (dt) values ('2017-07-05'),('2017-07-06'),('2017-09-28');```

## License

Overtime is licensed under the [MIT License](LICENSE).
