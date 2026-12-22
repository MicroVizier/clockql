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
DELIMITER ;

-- Freeze the session clock on a Monday so the timer never depends on wall time or weekends.
SET timestamp = UNIX_TIMESTAMP('2024-01-08 09:00:00');
CALL run();
SET timestamp = UNIX_TIMESTAMP('2024-01-08 09:15:00');
CALL run();
CALL check_result('Repeated run keeps the original timer',
    (SELECT COUNT(*) = 1 AND MIN(dt) = '2024-01-08' AND MIN(`start`) = '09:00:00' AND COUNT(`end`) = 0 FROM log));

SET timestamp = UNIX_TIMESTAMP('2024-01-08 10:00:00');
CALL pause();
CALL check_result('Pause closes the timer after one hour',
    (SELECT `end` = '10:00:00' AND total = '01:00:00' FROM log WHERE dt = '2024-01-08'));

-- A second session should add to the first, including the manual extension.
CALL run();
SET timestamp = UNIX_TIMESTAMP('2024-01-08 10:20:00');
CALL pausePlus('00:10:00');
CALL check_result('PausePlus adds ten minutes to the second session',
    (SELECT total = '01:30:00' FROM sumec WHERE dt = '2024-01-08'));

-- Exercise both manual input formats and the month boundary across New Year.
INSERT INTO log (dt, `start`, total) VALUES ('2023-12-28', '08:00', '08:00');
INSERT INTO log (dt, `start`, `end`) VALUES ('2023-12-29', '07:00', '17:00');
CALL check_result('Eight hours meet the weekday target',
    (SELECT target = '08:00:00' AND overtime = '00:00:00' FROM sumec WHERE dt = '2023-12-28'));
CALL check_result('Ten hours produce two hours of overtime',
    (SELECT total = '10:00:00' AND overtime = '02:00:00' FROM sumec WHERE dt = '2023-12-29'));
CALL check_result('December summary excludes January sessions',
    (SELECT `celkem za měsíc` = '18:00:00' AND `přesčas` = '02:00:00' FROM sum_last_month));

-- A weekday holiday and a Saturday should both count all work as time off in lieu.
INSERT INTO freeday (dt) VALUES ('2024-01-05');
INSERT INTO log (dt, `start`, total) VALUES ('2024-01-05', '09:00', '02:00'), ('2024-01-06', '09:00', '03:00');
CALL check_result('Holiday work has zero target and earns time off',
    (SELECT target = '00:00:00' AND free = '02:00:00' FROM sumec WHERE dt = '2024-01-05'));
CALL check_result('Weekend work has zero target and earns time off',
    (SELECT target = '00:00:00' AND free = '03:00:00' FROM sumec WHERE dt = '2024-01-06'));
CALL check_result('Current month summary excludes today',
    (SELECT `celkem za měsíc` = '05:00:00' FROM sum_this_month));

-- Keep another session on each date to isolate recalculation from empty-day semantics.
INSERT INTO log (dt, `start`, total) VALUES
    ('2024-01-09', '08:00', '04:00'), ('2024-01-09', '13:00', '02:00'), ('2024-01-10', '08:00', '03:00');
UPDATE log SET dt = '2024-01-10' WHERE dt = '2024-01-09' AND `start` = '13:00:00';
CALL check_result('Moving a session credits the destination day',
    (SELECT total = '05:00:00' FROM sumec WHERE dt = '2024-01-10'));
CALL check_result('Moving a session removes its hours from the original day',
    (SELECT total = '04:00:00' FROM sumec WHERE dt = '2024-01-09'));

-- Use a separate day so deletion is independent of the move. Check that the delete actually matched a row.
INSERT INTO log (dt, `start`, total) VALUES
    ('2024-01-11', '08:00', '03:00'), ('2024-01-11', '13:00', '02:00');
DELETE FROM log WHERE dt = '2024-01-11' AND `start` = '13:00:00';
SET @deleted_rows = ROW_COUNT();
CALL check_result('Deletion removes exactly one session', @deleted_rows = 1);
CALL check_result('Deleting a session preserves only the remaining hours',
    (SELECT total = '03:00:00' FROM sumec WHERE dt = '2024-01-11'));

CALL finish_tests();
