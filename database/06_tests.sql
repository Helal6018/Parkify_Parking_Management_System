-- =====================================================================
-- Parkify - 06_tests.sql
-- Proves the business rules work. Runs inside a transaction and rolls
-- back at the end, so the demo data is left untouched.
--   psql -U postgres -d parkify -f 06_tests.sql
-- =====================================================================
\set ON_ERROR_STOP on
BEGIN;

CREATE TEMP TABLE test_result (name TEXT, passed BOOLEAN, detail TEXT) ON COMMIT DROP;

-- Helper: run a statement that MUST fail
-- p_expect: a fragment the error message must contain, so a test can't
-- pass because of some unrelated error.
CREATE OR REPLACE FUNCTION pg_temp.expect_error(p_name TEXT, p_sql TEXT, p_expect TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
    EXECUTE p_sql;
    INSERT INTO test_result VALUES (p_name, FALSE, 'statement succeeded but should have failed');
EXCEPTION WHEN OTHERS THEN
    INSERT INTO test_result VALUES (p_name, SQLERRM ILIKE '%' || p_expect || '%', SQLERRM);
END;
$$;

-- Fixture: a future booking, used by tests 4 and 14 (seeded bookings age
-- into the past, so the tests make their own).
INSERT INTO reservation(user_id, vehicle_id, slot_id, start_time, end_time)
SELECT v.owner_id, v.vehicle_id, s.slot_id,
       date_trunc('hour', now()) + INTERVAL '2 days 10 hours',
       date_trunc('hour', now()) + INTERVAL '2 days 12 hours'
FROM vehicle v
JOIN parking_slot s ON s.lot_id = 1 AND s.slot_code = 'F1-06'
WHERE v.plate_no = 'DHA-GA-1234';
CREATE TEMP TABLE fx ON COMMIT DROP AS
SELECT * FROM reservation
WHERE reservation_id = currval(pg_get_serial_sequence('reservation', 'reservation_id'));

-- 1. Invalid email rejected by domain
DO $t$ BEGIN PERFORM pg_temp.expect_error('invalid email rejected',
  $q$SELECT register_user('X', 'not-an-email', NULL, 'pw')$q$, 'email_t'); END $t$;

-- 2. Duplicate plate rejected
DO $t$ BEGIN PERFORM pg_temp.expect_error('duplicate plate rejected',
  $q$INSERT INTO vehicle(owner_id, type_id, plate_no) VALUES (3, 2, 'DHA-GA-1234')$q$, 'vehicle_plate_no_key'); END $t$;

-- 3. Lower-case plate rejected by CHECK
DO $t$ BEGIN PERFORM pg_temp.expect_error('lower-case plate rejected',
  $q$INSERT INTO vehicle(owner_id, type_id, plate_no) VALUES (3, 2, 'dha-xx-1')$q$, 'vehicle_plate_no_check'); END $t$;

-- 4. Double booking prevented by EXCLUDE constraint
DO $t$ BEGIN PERFORM pg_temp.expect_error('double booking prevented',
  $q$INSERT INTO reservation(user_id, vehicle_id, slot_id, start_time, end_time)
     SELECT user_id, vehicle_id, slot_id, start_time + INTERVAL '30 minutes', end_time + INTERVAL '1 hour'
     FROM fx$q$, 'no_double_booking'); END $t$;

-- 5. SUV cannot reserve a Car slot
DO $t$ BEGIN PERFORM pg_temp.expect_error('oversize vehicle rejected',
  $q$INSERT INTO reservation(user_id, vehicle_id, slot_id, start_time, end_time)
     VALUES (4, 3, (SELECT slot_id FROM parking_slot WHERE lot_id = 1 AND slot_code = 'F1-05'),
             now() + INTERVAL '1 day', now() + INTERVAL '1 day 1 hour')$q$, 'too large'); END $t$;

-- 6. Cannot reserve with someone else's vehicle
DO $t$ BEGIN PERFORM pg_temp.expect_error('foreign vehicle rejected',
  $q$INSERT INTO reservation(user_id, vehicle_id, slot_id, start_time, end_time)
     VALUES (3, 5, (SELECT slot_id FROM parking_slot WHERE lot_id = 1 AND slot_code = 'F1-05'),
             now() + INTERVAL '1 day', now() + INTERVAL '1 day 1 hour')$q$, 'does not belong'); END $t$;

-- 7. Vehicle already parked cannot check in twice
DO $t$ BEGIN PERFORM pg_temp.expect_error('vehicle cannot be parked twice',
  format('CALL check_in(%L, %s, NULL)', 'DHA-GA-1234', (SELECT slot_id FROM parking_slot WHERE lot_id = 2 AND slot_code = 'G-09')), 'uq_active_session_vehicle'); END $t$;

-- 8. Occupied slot cannot take a second car
DO $t$ BEGIN PERFORM pg_temp.expect_error('occupied slot rejected',
  format('CALL check_in(%L, %s, NULL)', 'DHA-GA-6262', (SELECT slot_id FROM parking_slot WHERE lot_id = 1 AND slot_code = 'F0-05')), 'not available'); END $t$;

-- 9. Slot under maintenance rejected
DO $t$ BEGIN PERFORM pg_temp.expect_error('maintenance slot rejected',
  format('CALL check_in(%L, %s, NULL)', 'DHA-GHA-999', (SELECT slot_id FROM parking_slot WHERE lot_id = 3 AND slot_code = 'H1-08')), 'maintenance'); END $t$;

-- 10. Happy path: check in -> slot occupied -> check out -> bill -> pay
DO $$
DECLARE
    v_slot INT := (SELECT slot_id FROM parking_slot WHERE lot_id = 2 AND slot_code = 'G-10');
    v_sess INT; v_amt NUMERIC; v_pay INT; v_status TEXT; v_logs INT;
BEGIN
    CALL check_in('DHA-GA-6262', v_slot, v_sess);
    INSERT INTO test_result
    SELECT 'check-in marks slot occupied', status = 'occupied', status FROM parking_slot WHERE slot_id = v_slot;

    -- pretend the car stayed 2h 10m (=> 3 billable hours x 30 = 90)
    UPDATE parking_session SET entry_time = now() - INTERVAL '2 hours 10 minutes' WHERE session_id = v_sess;
    CALL check_out('DHA-GA-6262', v_sess, v_amt);
    INSERT INTO test_result VALUES ('fee = 3h x 30 = 90', v_amt = 90, v_amt::TEXT);

    INSERT INTO test_result
    SELECT 'check-out frees slot', status = 'available', status FROM parking_slot WHERE slot_id = v_slot;

    SELECT payment_id INTO v_pay FROM payment WHERE session_id = v_sess;
    CALL pay_bill(v_pay, 'card');
    SELECT status INTO v_status FROM payment WHERE payment_id = v_pay;
    INSERT INTO test_result
    SELECT 'payment marked paid with timestamp', v_status = 'paid' AND paid_at IS NOT NULL, v_status
    FROM payment WHERE payment_id = v_pay;

    SELECT count(*) INTO v_logs FROM slot_status_log WHERE slot_id = v_slot AND old_status IS NOT NULL;
    INSERT INTO test_result VALUES ('audit log captured 2 changes', v_logs >= 2, v_logs::TEXT);
END $$;

-- 11. Daily cap: 30 hours in a Car slot at lot 1 = 2 days x 400 = 800 (not 30 x 50 = 1500)
DO $$
DECLARE v_sess INT; v_amt NUMERIC;
BEGIN
    INSERT INTO parking_session(vehicle_id, slot_id, entry_time, exit_time)
    VALUES (9, (SELECT slot_id FROM parking_slot WHERE lot_id = 1 AND slot_code = 'F1-06'),
            now() - INTERVAL '40 hours', now() - INTERVAL '10 hours')
    RETURNING session_id INTO v_sess;
    v_amt := calculate_fee(v_sess);
    INSERT INTO test_result VALUES ('daily cap applied (800)', v_amt = 800, v_amt::TEXT);
END $$;

-- 12. Overstay surcharge: reserved 1h, stayed 2h -> 2x50 + 1x50x50% = 125
DO $$
DECLARE v_res INT; v_sess INT; v_amt NUMERIC;
    v_slot INT := (SELECT slot_id FROM parking_slot WHERE lot_id = 1 AND slot_code = 'F1-07');
BEGIN
    INSERT INTO reservation(user_id, vehicle_id, slot_id, start_time, end_time, status)
    VALUES (6, 5, v_slot, now() - INTERVAL '2 hours', now() - INTERVAL '1 hour', 'completed')
    RETURNING reservation_id INTO v_res;
    INSERT INTO parking_session(vehicle_id, slot_id, reservation_id, entry_time, exit_time)
    VALUES (5, v_slot, v_res, now() - INTERVAL '2 hours', now() - INTERVAL '1 minute')
    RETURNING session_id INTO v_sess;
    v_amt := calculate_fee(v_sess);
    INSERT INTO test_result VALUES ('overstay surcharge (125)', v_amt = 125, v_amt::TEXT);
END $$;

-- 13. Sensor event updates slot status
DO $$
DECLARE v_slot INT := (SELECT slot_id FROM parking_slot WHERE lot_id = 3 AND slot_code = 'H0-02');
BEGIN
    INSERT INTO sensor_event(sensor_id, is_occupied) SELECT sensor_id, TRUE FROM sensor WHERE slot_id = v_slot;
    INSERT INTO test_result
    SELECT 'sensor event sets occupied', status = 'occupied', status FROM parking_slot WHERE slot_id = v_slot;
END $$;

-- 14. Search excludes reserved slot during its window
INSERT INTO test_result
SELECT 'search hides reserved slot',
       NOT EXISTS (SELECT 1 FROM find_available_slots(1, 2::smallint, r.start_time, r.end_time) f
                   WHERE f.slot_id = r.slot_id),
       'fixture booking'
FROM fx r;

-- 19. Login: right password accepted, wrong one refused
INSERT INTO test_result
SELECT 'login checks the password',
       check_login('ayesha@example.com', 'parkify123') IS NOT NULL
       AND check_login('ayesha@example.com', 'wrong') IS NULL,
       'salted, iterated SHA-256';

-- 20. Same password, different stored hashes (per-user salt)
INSERT INTO test_result
SELECT 'passwords salted per user',
       count(DISTINCT password_hash) = count(*),
       count(*) || ' users share one password, all hashes differ'
FROM app_user;

-- Report ---------------------------------------------------------------
SELECT CASE WHEN passed THEN 'PASS' ELSE 'FAIL' END AS result, name, left(detail, 70) AS detail
FROM test_result;

SELECT count(*) FILTER (WHERE passed) || ' / ' || count(*) || ' tests passed' AS summary FROM test_result;

ROLLBACK;
