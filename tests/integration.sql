-- Collect independent assertion failures so one regression cannot hide the others.
CREATE TEMPORARY TABLE results (scenario VARCHAR(120), passed BOOLEAN NOT NULL);

DELIMITER |
CREATE PROCEDURE check_result(label_text VARCHAR(120), actual BOOLEAN)
BEGIN
    INSERT INTO results VALUES (label_text, actual IS TRUE);
END|

CREATE PROCEDURE finish_tests()
BEGIN
    SELECT IF(passed, 'PASS', 'FAIL'), scenario FROM results;
    SELECT COUNT(*), 'checks,', SUM(NOT passed), 'failed' FROM results;
    IF EXISTS (SELECT 1 FROM results WHERE NOT passed) THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Integration tests failed';
    END IF;
END|

-- Catch only the expected application error so unrelated database errors fail the run.
CREATE PROCEDURE check_early_clock_in()
BEGIN
    DECLARE rejected BOOLEAN DEFAULT FALSE;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLSTATE '45000' SET rejected = TRUE;
        CALL clock_in();
    END;
    CALL check_result('A future clock-out blocks an early restart', rejected);
END|

-- Bypass clock_in's initial check to reproduce a competing insert, even across dates.
CREATE PROCEDURE check_single_active_timer()
BEGIN
    DECLARE rejected BOOLEAN DEFAULT FALSE;
    BEGIN
        DECLARE CONTINUE HANDLER FOR 1062 SET rejected = TRUE;
        INSERT INTO time_entry (work_date, start_time) VALUES ('2024-01-09', '08:00:00');
    END;
    CALL check_result('A second open entry on another date violates the unique index',
        rejected AND (SELECT COUNT(*) = 1 FROM time_entry WHERE end_time IS NULL));
END|

-- A failed correction must never silently replace the supplied time with 23:59.
CREATE PROCEDURE check_rejected_end(label_text VARCHAR(120), requested_end TIME)
BEGIN
    DECLARE rejected BOOLEAN DEFAULT FALSE;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLSTATE '45000' SET rejected = TRUE;
        CALL clock_out_at(requested_end);
    END;
    CALL check_result(label_text, rejected);
END|

-- Each ordinary timer command must leave a forgotten timer available for explicit correction.
CREATE PROCEDURE check_forgotten_timer()
BEGIN
    DECLARE failures INT DEFAULT 0;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLSTATE '45000' SET failures = failures + 1;
        CALL clock_in();
        CALL clock_out();
        CALL clock_out_in('00:10:00');
    END;
    CALL check_result('Ordinary timer calls reject an unfinished timer from another day',
        failures = 3 AND (SELECT COUNT(*) = 1 FROM time_entry WHERE end_time IS NULL));
END|

-- A missing setting must not silently revert a custom workday to eight hours.
CREATE PROCEDURE check_missing_target()
BEGIN
    DECLARE rejected BOOLEAN DEFAULT FALSE;
    BEGIN
        DECLARE CONTINUE HANDLER FOR SQLSTATE '45000' SET rejected = TRUE;
        SET @missing_target = get_target_time('2024-01-08');
    END;
    CALL check_result('A missing weekday target raises an error', rejected);
END|
DELIMITER ;

-- Freeze the session clock on a Monday so the timer never depends on wall time or weekends.
SET timestamp = UNIX_TIMESTAMP('2024-01-08 09:00:00');
CALL clock_in();
CALL check_single_active_timer();
SET timestamp = UNIX_TIMESTAMP('2024-01-08 09:15:00');
CALL clock_in();
CALL check_result('Repeated clock_in keeps the original timer',
    (SELECT COUNT(*) = 1 AND MIN(work_date) = '2024-01-08'
        AND MIN(start_time) = '09:00:00' AND COUNT(end_time) = 0 FROM time_entry));

SET timestamp = UNIX_TIMESTAMP('2024-01-08 10:00:00');
CALL clock_out();
CALL check_result('clock_out closes the timer after one hour',
    (SELECT end_time = '10:00:00' AND duration = '01:00:00' FROM time_entry WHERE work_date = '2024-01-08'));

-- A second session should add to the first, including the manual extension.
CALL clock_in();
SET timestamp = UNIX_TIMESTAMP('2024-01-08 10:20:00');
CALL clock_out_in('00:10:00');
-- The offset sets the end time immediately, even though the session clock is still at 10:20.
CALL check_result('clock_out_in records a future end time immediately',
    (SELECT end_time = '10:30:00' FROM time_entry WHERE work_date = '2024-01-08' AND start_time = '10:00:00'));
CALL check_result('clock_out_in adds ten minutes to the second session',
    (SELECT duration = '01:30:00' FROM daily_summary WHERE work_date = '2024-01-08'));

-- A rejected restart followed by clock_out must never create a shift ending at 23:59.
CALL check_early_clock_in();
CALL clock_out();
CALL check_result('An early restart leaves the recorded time intact',
    (SELECT COUNT(*) = 2 AND MAX(end_time) = '10:30:00' AND SUM(TIME_TO_SEC(duration)) = 5400
     FROM time_entry WHERE work_date = '2024-01-08'));
SET timestamp = UNIX_TIMESTAMP('2024-01-08 10:30:00');
CALL clock_in();
CALL check_result('A timer can start exactly when the previous entry ends',
    (SELECT COUNT(*) = 1 FROM time_entry WHERE start_time = '10:30:00' AND end_time IS NULL));
SET timestamp = UNIX_TIMESTAMP('2024-01-08 10:45:00');
CALL clock_out();
CALL check_result('The new session adds only its own duration',
    (SELECT duration = '01:45:00' FROM daily_summary WHERE work_date = '2024-01-08'));

-- Exercise both manual input formats and the month boundary across New Year.
INSERT INTO time_entry (work_date, start_time, duration) VALUES ('2023-12-28', '08:00', '08:00');
INSERT INTO time_entry (work_date, start_time, end_time) VALUES ('2023-12-29', '07:00', '17:00');
CALL check_result('Eight hours meet the weekday target',
    (SELECT target_time = '08:00:00' AND overtime = '00:00:00' FROM daily_summary WHERE work_date = '2023-12-28'));
CALL check_result('Ten hours produce two hours of overtime',
    (SELECT duration = '10:00:00' AND overtime = '02:00:00' FROM daily_summary WHERE work_date = '2023-12-29'));
CALL check_result('December summary excludes January sessions',
    (SELECT monthly_duration = '18:00:00' AND overtime = '02:00:00'
        AND target_time = '16:00:00' AND time_off = '00:00:00' FROM previous_month_summary));

-- Check that the report joins a manual entry to its own daily summary and preserves the entry type.
INSERT INTO time_entry (entry_type, work_date, start_time, duration)
VALUES ('other', '2023-12-27', '10:00', '01:30');
CALL check_result('December report shows the manual entry and its daily total',
    (SELECT entry_type = 'other' AND end_time = '11:30:00' AND daily_duration = '01:30:00'
     FROM previous_month_report WHERE work_date = '2023-12-27'));

-- Wednesday is day three in the Monday-based report. A 90-minute entry represents 1.50 decimal hours.
CALL check_result('Report uses Monday-based weekdays and decimal hours',
    (SELECT weekday_number = 3 AND duration = '01:30:00' AND duration_hours = 1.50
     FROM previous_month_report WHERE work_date = '2023-12-27'));

-- A nonzero final digit exposes truncation even if a client accepts single-digit seconds.
INSERT INTO time_entry (work_date, start_time, duration) VALUES ('2023-12-26', '09:00', '00:44:23');
CALL check_result('Previous month report preserves negative overtime to the second',
    (SELECT CAST(overtime AS CHAR) = '-07:15:37'
     FROM previous_month_report WHERE work_date = '2023-12-26'));

-- A direct comparison can bypass the view's declared width. Clients must receive TIME, not a short string.
CALL check_result('Both previous month views expose overtime as TIME',
    (SELECT COUNT(*) = 2
     FROM information_schema.columns
     WHERE table_schema = DATABASE() AND table_name IN ('previous_month_report', 'previous_month_summary')
       AND column_name = 'overtime' AND data_type = 'time'));

-- The new deficit combines with the 6h30 shortfall on Dec 27 and 2h surplus on Dec 29.
CALL check_result('Previous month summary preserves the signed balance to the second',
    (SELECT CAST(overtime AS CHAR) = '-11:45:37' FROM previous_month_summary));

-- A weekday holiday and a Saturday should both count all work as time off in lieu.
INSERT INTO holiday (work_date) VALUES ('2024-01-05');
INSERT INTO time_entry (work_date, start_time, duration) VALUES
    ('2024-01-05', '09:00', '02:00'), ('2024-01-06', '09:00', '03:00');
CALL check_result('Holiday work has zero target and earns time off',
    (SELECT target_time = '00:00:00' AND time_off = '02:00:00' FROM daily_summary WHERE work_date = '2024-01-05'));
CALL check_result('Weekend work has zero target and earns time off',
    (SELECT target_time = '00:00:00' AND time_off = '03:00:00' FROM daily_summary WHERE work_date = '2024-01-06'));
CALL check_result('Current month summary excludes today',
    (SELECT monthly_duration = '05:00:00' FROM current_month_summary));

-- The last deletion must remove the target from both reporting periods without losing the snapshot.
INSERT INTO time_entry (work_date, start_time, duration) VALUES
    ('2023-12-25', '08:00', '02:00'), ('2024-01-04', '08:00', '02:00');
DELETE FROM time_entry WHERE work_date IN ('2023-12-25', '2024-01-04');
CALL check_result('Previous month ignores the target of an emptied weekday',
    (SELECT target_time = '32:00:00' AND overtime = '-11:45:37' FROM previous_month_summary));
CALL check_result('Current month ignores the target of an emptied weekday',
    (SELECT target_time = '00:00:00' AND monthly_duration = '05:00:00' FROM current_month_summary));

-- Keep another session on each date to isolate recalculation from empty-day semantics.
INSERT INTO time_entry (work_date, start_time, duration) VALUES
    ('2024-01-09', '08:00', '04:00'), ('2024-01-09', '13:00', '02:00'), ('2024-01-10', '08:00', '03:00');
UPDATE time_entry SET work_date = '2024-01-10' WHERE work_date = '2024-01-09' AND start_time = '13:00:00';
CALL check_result('Moving a session credits the destination day',
    (SELECT duration = '05:00:00' FROM daily_summary WHERE work_date = '2024-01-10'));
CALL check_result('Moving a session removes its hours from the original day',
    (SELECT duration = '04:00:00' FROM daily_summary WHERE work_date = '2024-01-09'));

-- Use a separate day so deletion is independent of the move. Check that the delete actually matched a row.
INSERT INTO time_entry (work_date, start_time, duration) VALUES
    ('2024-01-11', '08:00', '03:00'), ('2024-01-11', '13:00', '02:00');
DELETE FROM time_entry WHERE work_date = '2024-01-11' AND start_time = '13:00:00';
SET @deleted_rows = ROW_COUNT();
CALL check_result('Deletion removes exactly one session', @deleted_rows = 1);
CALL check_result('Deleting a session preserves only the remaining hours',
    (SELECT duration = '03:00:00' FROM daily_summary WHERE work_date = '2024-01-11'));

-- A fractional workday must affect new summaries without changing the balance on an existing date.
UPDATE settings SET weekday_target = '07:30:00' WHERE id = 1;
INSERT INTO time_entry (work_date, start_time, duration) VALUES
    ('2024-01-12', '08:00', '08:00'), ('2024-01-11', '13:00', '01:00');
CALL check_result('A custom target changes overtime for new dates',
    (SELECT target_time = '07:30:00' AND overtime = '00:30:00' FROM daily_summary WHERE work_date = '2024-01-12'));
CALL check_result('Another entry on an existing date keeps the original target',
    (SELECT target_time = '08:00:00' AND overtime = '-04:00:00' FROM daily_summary WHERE work_date = '2024-01-11'));
-- Check the function directly so saved summaries cannot mask a change in holiday or weekend rules.
CALL check_result('Non-working days still have a zero target',
    get_target_time('2024-01-05') = '00:00:00' AND get_target_time('2024-01-06') = '00:00:00');

-- Reusing the emptied date restores its original target even after a configuration change.
INSERT INTO time_entry (work_date, start_time, duration) VALUES ('2024-01-04', '08:00', '08:00');
CALL check_result('An emptied date retains its original target when reused',
    (SELECT target_time = '08:00:00' AND monthly_duration = '13:00:00' AND overtime = '05:00:00'
     FROM current_month_summary));

-- A zero-duration entry still represents an explicitly recorded workday. After moving the only
-- February entry to that day, the empty February summary must match a month with no entries.
SET timestamp = UNIX_TIMESTAMP('2024-03-02 12:00:00');
INSERT INTO time_entry (work_date, start_time, duration) VALUES
    ('2024-02-29', '09:00', '07:30'), ('2024-03-01', '08:00', '00:00');
CALL check_result('Leap day contributes to February totals',
    (SELECT target_time = '07:30:00' AND monthly_duration = '07:30:00' FROM previous_month_summary));
CALL check_result('A completed zero-duration entry still counts its target',
    (SELECT target_time = '07:30:00' AND overtime = '-07:30:00' FROM current_month_summary));
UPDATE time_entry SET work_date = '2024-03-01' WHERE work_date = '2024-02-29';
CALL check_result('Moving the last entry out of a month removes its target',
    (SELECT target_time IS NULL AND monthly_duration IS NULL AND overtime IS NULL FROM previous_month_summary));
CALL check_result('The destination month counts the merged day only once',
    (SELECT target_time = '07:30:00' AND monthly_duration = '07:30:00' AND overtime = '00:00:00'
     FROM current_month_summary));

-- Cross a month boundary so an accidental use of today's date is visible in both summaries.
SET timestamp = UNIX_TIMESTAMP('2024-04-30 08:00:00');
CALL clock_in();
SET timestamp = UNIX_TIMESTAMP('2024-04-30 12:30:00');
CALL clock_out_at('12:00:00');
CALL clock_in();
SET timestamp = UNIX_TIMESTAMP('2024-05-02 09:00:00');
CALL check_forgotten_timer();
CALL check_rejected_end('An end before the timer start is rejected', '12:29:59');
CALL check_rejected_end('An end after midnight is rejected', '24:00:01');
CALL check_rejected_end('A missing end time is rejected', NULL);
CALL check_result('Rejected corrections preserve the original timer',
    (SELECT COUNT(*) = 1 FROM time_entry WHERE work_date = '2024-04-30'
        AND start_time = '12:30:00' AND end_time IS NULL AND duration IS NULL));
CALL clock_out_at('16:30:00');
CALL check_result('Correction counts both sessions on the original day only',
    (SELECT duration = '08:00:00' FROM daily_summary WHERE work_date = '2024-04-30')
    AND NOT EXISTS (SELECT 1 FROM daily_summary WHERE work_date = CURRENT_DATE()));
CALL check_rejected_end('An explicit end requires an active timer', '16:30:00');

-- The last second of the day must count, and a corrected timer must free the active slot.
SET timestamp = UNIX_TIMESTAMP('2024-05-02 23:59:59');
CALL clock_in();
CALL clock_out_at('24:00:00');
CALL check_result('An exact midnight end includes the last second of the work date',
    (SELECT duration = '00:00:01' FROM daily_summary WHERE work_date = CURRENT_DATE()));

DELETE FROM settings WHERE id = 1;
CALL check_missing_target();
CALL check_result('Weekend targets are independent of weekday settings',
    get_target_time('2024-01-06') = '00:00:00');

CALL finish_tests();
