-- SPDX-License-Identifier: MIT

/*
	-- DOCHÁZKA – PŘESČASY
    
    -- INSTALACE: stačí spustit tento krátký skript.
    
    -- Spustí měření. Pokud už nějaké běží, nedělá nic. Vrací už odpracovaný čas za den.
    CALL clockql.clock_in();
    
    -- Ukončí měření, pokud nějaké běží. Vrací odpracovaný čas za den.
	CALL clockql.clock_out();
    
    -- Vím, že budu končit za 10 minut.
	CALL clockql.clock_out_in('00:10:00');
    
    -- Zobrazí dnešní měření.
    SELECT * FROM clockql.time_entry where work_date = CURRENT_DATE() order by start_time;
    
    -- Report za poslední měsíc.
	SELECT * FROM clockql.previous_month_report;
    
    -- Součty za poslední měsíc.
	SELECT * FROM clockql.previous_month_summary;
    
    -- Součty za tento měsíc do včerejšího dne.
	SELECT * FROM clockql.current_month_summary;
    
    -- Ruční zadání osmihodinové práce začínající v sedm ráno.
    insert into clockql.time_entry (work_date, start_time, duration)
    values ('2017-05-02', '07:00', '08:00');
    
    -- Ruční zadání jednodenní dovolené (vícedenní rozsah není možné zadávat).
    insert into clockql.time_entry (entry_type, work_date, start_time, duration)
    values ('holiday', '2017-06-14', '08:00', '08:00');

    -- Ruční zadání návštěvy lékaře.
    insert into clockql.time_entry (entry_type, work_date, start_time, end_time, note)
    values ('other', '2017-07-18', '13:38', '15:04', 'Návštěva lékaře');
    
     -- Příklad zadání volných dní (svátků).
	insert ignore into clockql.holiday (work_date) values ('2017-07-05'),('2017-07-06'),('2017-09-28');

    -- Add holidays before recording work so the daily target is set to zero.
*/

CREATE DATABASE IF NOT EXISTS `clockql`; -- DEFAULT CHARACTER SET utf8 COLLATE utf8_czech_ci;

USE clockql;

CREATE TABLE IF NOT EXISTS `daily_summary` ( -- součty za den
	`work_date` date not null,
	`target_time` time not null default '08:00', -- NORMA 8h
    `overtime` time, -- přesčas
    `time_off` time, -- den volna
	`duration` time, -- celkem za den
	PRIMARY KEY (`work_date`),
	KEY `duration` (`duration`),
	KEY `target_time` (`target_time`),
	KEY `overtime` (`overtime`),    
	KEY `time_off` (`time_off`)
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `time_entry` (
	`id` int(11) unsigned NOT NULL AUTO_INCREMENT,
	`entry_type` ENUM('job','holiday','other') NOT NULL DEFAULT 'job',
	`work_date` date not null,
	`start_time` time not null,
	`end_time` time,
	`duration` time,
	`note` varchar(255),
	PRIMARY KEY (`id`),
	KEY `work_date` (`work_date`),
	KEY `entry_type` (`entry_type`),
	KEY `duration` (`duration`),
	FOREIGN KEY (`work_date`) REFERENCES daily_summary (work_date) ON DELETE CASCADE ON UPDATE CASCADE
) ENGINE=InnoDB;

CREATE TABLE IF NOT EXISTS `holiday` ( -- tabulka svátků – předpis pro nastavení daily_summary.target_time=0
	`work_date` date not null,
	`note` varchar(255),
    PRIMARY KEY (`work_date`)
) ENGINE=InnoDB;

insert ignore holiday (work_date) values -- example of days off
('2017-07-05'),('2017-07-06'),('2017-09-28'),('2017-11-17'),('2017-12-25'),('2017-12-26');

DROP view IF EXISTS `previous_month_report`;
create view previous_month_report as
select
    WEEKDAY(time_entry.work_date) + 1 `den v týdnu`,
    time_entry.work_date `datum`,
    time_entry.start_time `začátek`,
    time_entry.end_time `konec`,
    time_entry.duration `celkem`,
    cast(time_to_sec(time_entry.duration) / (60 * 60) as decimal(10, 2)) `celkem hodin`,
    daily_summary.target_time `norma`,
    TIME_FORMAT(daily_summary.overtime, '%T') `přesčas`,
    daily_summary.time_off `den volna`,
    daily_summary.duration as `celkem za den`,
    time_entry.entry_type `druh`,
    ifnull(time_entry.note, '') `poznámka`
from time_entry
join daily_summary on daily_summary.work_date = time_entry.work_date
WHERE time_entry.work_date BETWEEN
		ADDDATE(LAST_DAY(DATE_SUB(CURRENT_DATE(),INTERVAL 2 MONTH)), INTERVAL 1 DAY)
		AND 
		ADDDATE(LAST_DAY(DATE_SUB(CURRENT_DATE(),INTERVAL 1 MONTH)), INTERVAL 0 DAY)
order by time_entry.work_date, time_entry.start_time;

DROP view IF EXISTS `previous_month_summary`;
create view previous_month_summary as
SELECT 
SEC_TO_TIME(SUM(TIME_TO_SEC(target_time))) `norma`,
TIME_FORMAT(SEC_TO_TIME(SUM(TIME_TO_SEC(overtime))), '%T') `přesčas`,
SEC_TO_TIME(SUM(TIME_TO_SEC(time_off))) `den volna`,
SEC_TO_TIME(SUM(TIME_TO_SEC(duration))) `celkem za měsíc`
FROM clockql.daily_summary
WHERE work_date BETWEEN
	ADDDATE(LAST_DAY(DATE_SUB(CURRENT_DATE(),INTERVAL 2 MONTH)), INTERVAL 1 DAY)
	AND 
	ADDDATE(LAST_DAY(DATE_SUB(CURRENT_DATE(),INTERVAL 1 MONTH)), INTERVAL 0 DAY);
    
DROP view IF EXISTS `current_month_summary`; -- tento měsíc do včerejšího dne
create view current_month_summary as
SELECT 
SEC_TO_TIME(SUM(TIME_TO_SEC(target_time))) `norma`,
SEC_TO_TIME(SUM(TIME_TO_SEC(overtime))) `přesčas`,
SEC_TO_TIME(SUM(TIME_TO_SEC(time_off))) `den volna`,
SEC_TO_TIME(SUM(TIME_TO_SEC(duration))) `celkem za měsíc`
FROM clockql.daily_summary
WHERE work_date BETWEEN
	ADDDATE(LAST_DAY(DATE_SUB(CURRENT_DATE(),INTERVAL 1 MONTH)), INTERVAL 1 DAY)
	AND 
	DATE_SUB(CURRENT_DATE(), INTERVAL 1 DAY); -- do včera    

DROP PROCEDURE IF EXISTS recalculate_daily_summary;
delimiter |
CREATE PROCEDURE recalculate_daily_summary(_dt date)
BEGIN
	
	update daily_summary set
    duration = (
		select SEC_TO_TIME(sum(TIME_TO_SEC(duration)))
		from time_entry where work_date = _dt and duration is not null
	)
	where work_date = _dt;
    
    update daily_summary set overtime = TIMEDIFF(duration, target_time)
    where work_date = _dt and duration is not null;
    
    update daily_summary set time_off = if(target_time = 0, TIMEDIFF(duration, target_time), 0)
    where work_date = _dt and duration is not null;
  
END|
delimiter ;

DROP TRIGGER IF EXISTS time_entry_before_insert;
delimiter |
CREATE TRIGGER time_entry_before_insert BEFORE INSERT ON time_entry
FOR EACH ROW
BEGIN
	
    if (new.work_date is null) then SET NEW.work_date = current_date(); end if;
    if (new.start_time is null) then SET NEW.start_time = current_time(); end if;
    
    insert ignore into daily_summary(work_date, target_time) values (new.work_date, get_target_time(new.work_date));
    
    -- konec nemůže být menší než začátek, leda by to někdo stopnul druhý den ráno
    if (new.start_time > new.end_time) then
		set new.end_time = '23:59';
    end if;
    
    if (new.end_time is null and new.duration is not null) then
		set new.end_time = ADDTIME(new.start_time, new.duration);
    end if;
    
    if (new.end_time is not null) then
        set new.duration = TIMEDIFF(new.end_time, new.start_time);
    end if;    
    
END|
delimiter ;

DROP TRIGGER IF EXISTS time_entry_after_insert;
delimiter |
CREATE TRIGGER time_entry_after_insert AFTER INSERT ON time_entry
FOR EACH ROW
BEGIN
	call recalculate_daily_summary(new.work_date);
END|
delimiter ;

DROP TRIGGER IF EXISTS time_entry_before_update;
delimiter |
CREATE TRIGGER time_entry_before_update BEFORE UPDATE ON time_entry
FOR EACH ROW
BEGIN

	-- konec nemůže být menší než začátek, leda by to někdo stopnul druhý den ráno
	if (new.start_time > new.end_time) then
		set new.end_time = '23:59';
    end if;

	if (new.duration != old.duration or (new.duration is not null and old.duration is null)) then
		set new.end_time = ADDTIME(new.start_time, new.duration);
    end if;

	set new.duration = TIMEDIFF(new.end_time, new.start_time);
    
END|
delimiter ;

DROP TRIGGER IF EXISTS time_entry_after_update;
delimiter |
CREATE TRIGGER time_entry_after_update AFTER UPDATE ON time_entry
FOR EACH ROW
BEGIN
	if old.work_date <> new.work_date then
		call recalculate_daily_summary(old.work_date);
	end if;

	call recalculate_daily_summary(new.work_date);
END|
delimiter ;

DROP TRIGGER IF EXISTS daily_summary_before_update;
delimiter |
CREATE TRIGGER daily_summary_before_update BEFORE UPDATE ON daily_summary
FOR EACH ROW
BEGIN

	set new.overtime = TIMEDIFF(new.duration, new.target_time);
	set new.time_off = if(new.target_time = 0, TIMEDIFF(new.duration, new.target_time), CAST(0 as time));
    
END|
delimiter ;

DROP TRIGGER IF EXISTS time_entry_after_delete;
delimiter |
CREATE TRIGGER time_entry_after_delete AFTER DELETE ON time_entry
FOR EACH ROW
BEGIN
	call recalculate_daily_summary(old.work_date);
END|
delimiter ;

DROP PROCEDURE IF EXISTS clock_in;
delimiter |
CREATE PROCEDURE clock_in()
BEGIN

	declare _id int(11) unsigned;
	declare _total time;
	declare _open time;
	declare _last_end time;
	
    set _id = (select id from time_entry where end_time is null limit 1);
	
    if (_id is null) then begin -- předchozí měření už skončilo
		set _last_end = (select max(end_time) from time_entry where work_date = current_date());
		insert into time_entry (start_time) values ( if(_last_end > current_time(), _last_end, current_time()) );
        set _id = (select LAST_INSERT_ID());
    end; end if;
    
    set _total = (select SEC_TO_TIME(sum(TIME_TO_SEC(duration)))
    from time_entry where work_date = CURRENT_DATE() and duration is not null);
    
    set _open = (select TIMEDIFF(current_time(), start_time)  from time_entry where end_time is null);
    
    set _total = ADDTIME( CAST(ifnull(_total, 0) AS time), CAST(ifnull(_open, 0) AS time) );
    
    select _total `celkem za den`, cast(time_to_sec(_total) / (60 * 60) as decimal(10, 2)) `hodin`;
  
END|
delimiter ;

DROP PROCEDURE IF EXISTS clock_out;
delimiter |
CREATE PROCEDURE clock_out()
BEGIN
	
    update time_entry set end_time = current_time() where end_time is null;
    
    select duration `celkem za den`, cast(time_to_sec(duration) / (60 * 60) as decimal(10, 2)) `hodin`
    from daily_summary where work_date = CURRENT_DATE();
  
END|
delimiter ;

DROP PROCEDURE IF EXISTS clock_out_in;
delimiter |
CREATE PROCEDURE clock_out_in(_add time)
BEGIN
	
    update time_entry set end_time = ADDTIME(current_time(), _add) where end_time is null;
    
    select duration `celkem za den`, cast(time_to_sec(duration) / (60 * 60) as decimal(10, 2)) `hodin`
    from daily_summary where work_date = CURRENT_DATE();
  
END|
delimiter ;

DROP FUNCTION IF EXISTS `get_target_time`;
DELIMITER |
CREATE FUNCTION `get_target_time`(_dt date)
RETURNS time
READS SQL DATA
BEGIN
	declare result time;    
	
	if (select 1=1 from holiday where work_date = _dt limit 1) then
		set result = '00:00'; -- svátek
	else -- sobota a neděle je automaticky norma 0, jinak 8h
		set result = if (WEEKDAY(_dt) +1 > 5, '00:00','08:00');
    end if;
    
    return result;
END |
DELIMITER ;
