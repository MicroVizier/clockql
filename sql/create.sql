-- SPDX-License-Identifier: MIT

/*
    ClockQL tracks working hours and overtime. Run this script to install it.

    -- Start a timer if none is running and return today's total, including the open entry.
    CALL clockql.clock_in();

    -- Close the open entry and return today's total.
    CALL clockql.clock_out();

    -- Alternatively, record an end time ten minutes from now.
    CALL clockql.clock_out_in('00:10:00');

    -- Close a forgotten timer at 4:30 PM on its original work date.
    CALL clockql.clock_out_at('16:30:00');

    -- List today's entries in chronological order.
    SELECT *
    FROM clockql.time_entry
    WHERE work_date = CURRENT_DATE()
    ORDER BY start_time;

    -- Show individual entries and totals for the previous month.
    SELECT * FROM clockql.previous_month_report;
    SELECT * FROM clockql.previous_month_summary;

    -- Show totals for the current month through yesterday.
    SELECT * FROM clockql.current_month_summary;

    -- Record eight hours of work starting at 7 AM.
    INSERT INTO clockql.time_entry (work_date, start_time, duration)
    VALUES ('2017-05-02', '07:00', '08:00');

    -- Record one day of leave. Use a separate entry for each day.
    INSERT INTO clockql.time_entry (entry_type, work_date, start_time, duration)
    VALUES ('holiday', '2017-06-14', '08:00', '08:00');

    -- Record a medical appointment.
    INSERT INTO clockql.time_entry (entry_type, work_date, start_time, end_time, note)
    VALUES ('other', '2017-07-18', '13:38', '15:04', 'Medical appointment');

    -- Add public holidays before recording work so the daily target is set to zero.
    INSERT IGNORE INTO clockql.holiday (work_date)
    VALUES ('2017-07-05'), ('2017-07-06'), ('2017-09-28');
*/

CREATE DATABASE IF NOT EXISTS `clockql`; -- DEFAULT CHARACTER SET utf8 COLLATE utf8_czech_ci;

USE clockql;

-- A single weekday target shared by all clients. Reinstalling preserves the user's choice.
CREATE TABLE IF NOT EXISTS settings (
    id TINYINT PRIMARY KEY CHECK (id = 1),
    weekday_target TIME NOT NULL CHECK (weekday_target > '00:00:00' AND weekday_target < '24:00:00')
) ENGINE = InnoDB;

INSERT IGNORE INTO settings (id, weekday_target) VALUES (1, '08:00:00');

-- Daily totals for each date with recorded entries
CREATE TABLE IF NOT EXISTS `daily_summary` (
    `work_date` DATE NOT NULL,
    `target_time` TIME NOT NULL, -- Snapshot taken when the first entry creates the summary
    `overtime` TIME, -- Signed difference between duration and target time
    `time_off` TIME, -- Time off earned by working on a day with a zero target
    `duration` TIME, -- Total duration of completed entries
    PRIMARY KEY (`work_date`),
    KEY `duration` (`duration`),
    KEY `target_time` (`target_time`),
    KEY `overtime` (`overtime`),
    KEY `time_off` (`time_off`)
) ENGINE = InnoDB;

CREATE TABLE IF NOT EXISTS `time_entry` (
    `id` INT(11) UNSIGNED NOT NULL AUTO_INCREMENT,
    `entry_type` ENUM('job', 'holiday', 'other') NOT NULL DEFAULT 'job',
    `work_date` DATE NOT NULL,
    `start_time` TIME NOT NULL,
    `end_time` TIME,
    `duration` TIME,
    `note` VARCHAR(255),
    PRIMARY KEY (`id`),
    -- All open entries compete for the same key. Completed entries may share NULL.
    UNIQUE KEY single_active_timer ((IF(end_time IS NULL, 1, NULL))),
    KEY `work_date` (`work_date`),
    KEY `entry_type` (`entry_type`),
    KEY `duration` (`duration`),
    FOREIGN KEY (`work_date`) REFERENCES daily_summary (work_date)
        ON DELETE CASCADE
        ON UPDATE CASCADE
) ENGINE = InnoDB;

-- Public holidays have a zero target time.
CREATE TABLE IF NOT EXISTS `holiday` (
    `work_date` DATE NOT NULL,
    `note` VARCHAR(255),
    PRIMARY KEY (`work_date`)
) ENGINE = InnoDB;

DROP VIEW IF EXISTS `previous_month_report`;
CREATE VIEW previous_month_report AS
SELECT
    WEEKDAY(time_entry.work_date) + 1 AS weekday_number,
    time_entry.work_date,
    time_entry.start_time,
    time_entry.end_time,
    time_entry.duration,
    CAST(TIME_TO_SEC(time_entry.duration) / (60 * 60) AS DECIMAL(10, 2)) AS duration_hours,
    daily_summary.target_time,
    daily_summary.overtime,
    daily_summary.time_off,
    daily_summary.duration AS daily_duration,
    time_entry.entry_type,
    IFNULL(time_entry.note, '') AS note
FROM time_entry
JOIN daily_summary ON daily_summary.work_date = time_entry.work_date
WHERE time_entry.work_date BETWEEN
    ADDDATE(LAST_DAY(DATE_SUB(CURRENT_DATE(), INTERVAL 2 MONTH)), INTERVAL 1 DAY)
    AND ADDDATE(LAST_DAY(DATE_SUB(CURRENT_DATE(), INTERVAL 1 MONTH)), INTERVAL 0 DAY)
ORDER BY time_entry.work_date, time_entry.start_time;

-- Keep historical targets on empty dates, but count only dates with completed entries.
DROP VIEW IF EXISTS `previous_month_summary`;
CREATE VIEW previous_month_summary AS
SELECT
    SEC_TO_TIME(SUM(TIME_TO_SEC(target_time))) AS target_time,
    SEC_TO_TIME(SUM(TIME_TO_SEC(overtime))) AS overtime,
    SEC_TO_TIME(SUM(TIME_TO_SEC(time_off))) AS time_off,
    SEC_TO_TIME(SUM(TIME_TO_SEC(duration))) AS monthly_duration
FROM clockql.daily_summary
WHERE duration IS NOT NULL AND work_date BETWEEN
    ADDDATE(LAST_DAY(DATE_SUB(CURRENT_DATE(), INTERVAL 2 MONTH)), INTERVAL 1 DAY)
    AND ADDDATE(LAST_DAY(DATE_SUB(CURRENT_DATE(), INTERVAL 1 MONTH)), INTERVAL 0 DAY);

-- Exclude today because work may still be in progress.
DROP VIEW IF EXISTS `current_month_summary`;
CREATE VIEW current_month_summary AS
SELECT
    SEC_TO_TIME(SUM(TIME_TO_SEC(target_time))) AS target_time,
    SEC_TO_TIME(SUM(TIME_TO_SEC(overtime))) AS overtime,
    SEC_TO_TIME(SUM(TIME_TO_SEC(time_off))) AS time_off,
    SEC_TO_TIME(SUM(TIME_TO_SEC(duration))) AS monthly_duration
FROM clockql.daily_summary
WHERE duration IS NOT NULL AND work_date BETWEEN
    ADDDATE(LAST_DAY(DATE_SUB(CURRENT_DATE(), INTERVAL 1 MONTH)), INTERVAL 1 DAY)
    AND DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY);

DROP PROCEDURE IF EXISTS recalculate_daily_summary;
DELIMITER |
CREATE PROCEDURE recalculate_daily_summary(_dt DATE)
BEGIN
    UPDATE daily_summary
    SET duration = (
        SELECT SEC_TO_TIME(SUM(TIME_TO_SEC(duration)))
        FROM time_entry
        WHERE work_date = _dt AND duration IS NOT NULL
    )
    WHERE work_date = _dt;

    UPDATE daily_summary
    SET overtime = TIMEDIFF(duration, target_time)
    WHERE work_date = _dt AND duration IS NOT NULL;

    UPDATE daily_summary
    SET time_off = IF(target_time = 0, TIMEDIFF(duration, target_time), 0)
    WHERE work_date = _dt AND duration IS NOT NULL;
END|
DELIMITER ;

DROP TRIGGER IF EXISTS time_entry_before_insert;
DELIMITER |
CREATE TRIGGER time_entry_before_insert
BEFORE INSERT ON time_entry
FOR EACH ROW
BEGIN
    IF (NEW.work_date IS NULL) THEN
        SET NEW.work_date = CURRENT_DATE();
    END IF;

    IF (NEW.start_time IS NULL) THEN
        SET NEW.start_time = CURRENT_TIME();
    END IF;

    INSERT IGNORE INTO daily_summary (work_date, target_time)
    VALUES (NEW.work_date, get_target_time(NEW.work_date));

    -- If the timer was stopped after midnight, cap the entry at 23:59 on its start date.
    IF (NEW.start_time > NEW.end_time) THEN
        SET NEW.end_time = '23:59';
    END IF;

    IF (NEW.end_time IS NULL AND NEW.duration IS NOT NULL) THEN
        SET NEW.end_time = ADDTIME(NEW.start_time, NEW.duration);
    END IF;

    IF (NEW.end_time IS NOT NULL) THEN
        SET NEW.duration = TIMEDIFF(NEW.end_time, NEW.start_time);
    END IF;
END|
DELIMITER ;

DROP TRIGGER IF EXISTS time_entry_after_insert;
DELIMITER |
CREATE TRIGGER time_entry_after_insert
AFTER INSERT ON time_entry
FOR EACH ROW
BEGIN
    CALL recalculate_daily_summary(NEW.work_date);
END|
DELIMITER ;

DROP TRIGGER IF EXISTS time_entry_before_update;
DELIMITER |
CREATE TRIGGER time_entry_before_update
BEFORE UPDATE ON time_entry
FOR EACH ROW
BEGIN
    -- If the timer was stopped after midnight, cap the entry at 23:59 on its start date.
    IF (NEW.start_time > NEW.end_time) THEN
        SET NEW.end_time = '23:59';
    END IF;

    IF (NEW.duration != OLD.duration OR (NEW.duration IS NOT NULL AND OLD.duration IS NULL)) THEN
        SET NEW.end_time = ADDTIME(NEW.start_time, NEW.duration);
    END IF;

    SET NEW.duration = TIMEDIFF(NEW.end_time, NEW.start_time);
END|
DELIMITER ;

DROP TRIGGER IF EXISTS time_entry_after_update;
DELIMITER |
CREATE TRIGGER time_entry_after_update
AFTER UPDATE ON time_entry
FOR EACH ROW
BEGIN
    IF OLD.work_date <> NEW.work_date THEN
        CALL recalculate_daily_summary(OLD.work_date);
    END IF;

    CALL recalculate_daily_summary(NEW.work_date);
END|
DELIMITER ;

DROP TRIGGER IF EXISTS daily_summary_before_update;
DELIMITER |
CREATE TRIGGER daily_summary_before_update
BEFORE UPDATE ON daily_summary
FOR EACH ROW
BEGIN
    SET NEW.overtime = TIMEDIFF(NEW.duration, NEW.target_time);
    SET NEW.time_off = IF(NEW.target_time = 0, TIMEDIFF(NEW.duration, NEW.target_time), CAST(0 AS TIME));
END|
DELIMITER ;

DROP TRIGGER IF EXISTS time_entry_after_delete;
DELIMITER |
CREATE TRIGGER time_entry_after_delete
AFTER DELETE ON time_entry
FOR EACH ROW
BEGIN
    CALL recalculate_daily_summary(OLD.work_date);
END|
DELIMITER ;

DROP PROCEDURE IF EXISTS clock_in;
DELIMITER |
CREATE PROCEDURE clock_in()
BEGIN
    DECLARE _open_date DATE;
    DECLARE _message VARCHAR(128);
    DECLARE _total TIME;
    DECLARE _open TIME;
    DECLARE _last_end TIME;

    SET _open_date = (
        SELECT work_date
        FROM time_entry
        WHERE end_time IS NULL
    );

    IF _open_date <> CURRENT_DATE() THEN
        SET _message = CONCAT('Unfinished timer from ', _open_date, '. Use clock_out_at() to close it.');
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = _message;
    END IF;

    -- Start a new entry only when no timer is running.
    IF (_open_date IS NULL) THEN
        BEGIN
            SET _last_end = (
                SELECT MAX(end_time)
                FROM time_entry
                WHERE work_date = CURRENT_DATE()
            );

            -- A new timer must not overlap a previously recorded end time.
            IF _last_end > CURRENT_TIME() THEN
                SIGNAL SQLSTATE '45000'
                    SET MESSAGE_TEXT = 'Cannot clock in before the previous entry ends';
            END IF;

            INSERT INTO time_entry (work_date, start_time)
            VALUES (CURRENT_DATE(), CURRENT_TIME());
        END;
    END IF;

    SET _total = (
        SELECT SEC_TO_TIME(SUM(TIME_TO_SEC(duration)))
        FROM time_entry
        WHERE work_date = CURRENT_DATE() AND duration IS NOT NULL
    );

    SET _open = (
        SELECT TIMEDIFF(CURRENT_TIME(), start_time)
        FROM time_entry
        WHERE end_time IS NULL AND work_date = CURRENT_DATE()
    );

    SET _total = ADDTIME(
        CAST(IFNULL(_total, 0) AS TIME),
        CAST(IFNULL(_open, 0) AS TIME)
    );

    SELECT
        _total AS daily_duration,
        CAST(TIME_TO_SEC(_total) / (60 * 60) AS DECIMAL(10, 2)) AS daily_hours;
END|
DELIMITER ;

-- Only an explicit end time can close a timer from a different work date.
DROP PROCEDURE IF EXISTS finish_timer;
DELIMITER |
CREATE PROCEDURE finish_timer(_end_time TIME, _explicit BOOLEAN)
BEGIN
    DECLARE _id INT UNSIGNED;
    DECLARE _date DATE;
    DECLARE _start TIME;
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET _id = NULL;

    SELECT id, work_date, start_time INTO _id, _date, _start
    FROM time_entry WHERE end_time IS NULL;

    IF _id IS NULL THEN
        IF _explicit THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No timer is running';
        END IF;
        -- Repeated clock_out calls still return today's total.
        SET _date = CURRENT_DATE();
    ELSE
        IF NOT _explicit AND _date <> CURRENT_DATE() THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Use clock_out_at() to close a timer from another date';
        END IF;
        IF _end_time IS NULL OR _end_time < _start OR _end_time > '24:00:00' THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'End time must be between the timer start and 24:00:00';
        END IF;

        -- A concurrent edit or restart must not redirect this request to a different timer.
        UPDATE time_entry SET end_time = _end_time
        WHERE id = _id AND end_time IS NULL AND work_date = _date AND start_time = _start;
        IF ROW_COUNT() = 0 THEN
            SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'The active timer changed during clock-out';
        END IF;
    END IF;

    SELECT
        duration AS daily_duration,
        CAST(TIME_TO_SEC(duration) / (60 * 60) AS DECIMAL(10, 2)) AS daily_hours
    FROM daily_summary
    WHERE work_date = _date;
END|
DELIMITER ;

DROP PROCEDURE IF EXISTS clock_out;
CREATE PROCEDURE clock_out()
    CALL finish_timer(CURRENT_TIME(), FALSE);

DROP PROCEDURE IF EXISTS clock_out_in;
CREATE PROCEDURE clock_out_in(_add TIME)
    CALL finish_timer(ADDTIME(CURRENT_TIME(), _add), FALSE);

DROP PROCEDURE IF EXISTS clock_out_at;
CREATE PROCEDURE clock_out_at(_end_time TIME)
    CALL finish_timer(_end_time, TRUE);

DROP FUNCTION IF EXISTS `get_target_time`;
DELIMITER |
CREATE FUNCTION `get_target_time`(_dt DATE)
RETURNS TIME
READS SQL DATA
BEGIN
    DECLARE _target TIME;

    IF WEEKDAY(_dt) >= 5 OR EXISTS (
        SELECT 1 = 1
        FROM holiday
        WHERE work_date = _dt
    ) THEN
        RETURN '00:00:00';
    END IF;

    SET _target = (SELECT weekday_target FROM settings WHERE id = 1);
    IF _target IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Missing weekday target in clockql.settings (id = 1)';
    END IF;
    RETURN _target;
END|
DELIMITER ;
