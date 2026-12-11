-- =====================================================================
-- Parkify - Smart Parking Management System
-- MODULE 2 : Parking Lots, Slots, Sensors, Reservations, Sessions
--                                                  (Owner: Member 2)
-- ---------------------------------------------------------------------
-- Tables : parking_lot, parking_slot, sensor, sensor_event,
--          reservation, parking_session
-- Concepts shown : composite UNIQUE, EXCLUDE constraint (no double
--          booking), partial unique indexes, range types, set-returning
--          function, stored procedures, row-level triggers
-- =====================================================================

-- ---------------------------------------------------------------------
-- parking_lot : a physical parking facility
-- ---------------------------------------------------------------------
CREATE TABLE parking_lot (
    lot_id       SERIAL         PRIMARY KEY,
    name         VARCHAR(80)    NOT NULL UNIQUE,
    address      VARCHAR(200)   NOT NULL,
    city         VARCHAR(50)    NOT NULL,
    latitude     NUMERIC(9,6)   CHECK (latitude  BETWEEN -90  AND 90),
    longitude    NUMERIC(9,6)   CHECK (longitude BETWEEN -180 AND 180),
    total_floors SMALLINT       NOT NULL DEFAULT 1 CHECK (total_floors > 0),
    open_time    TIME           NOT NULL DEFAULT '00:00',
    close_time   TIME           NOT NULL DEFAULT '23:59',
    manager_id   INT            REFERENCES app_user(user_id) ON DELETE SET NULL
);

-- ---------------------------------------------------------------------
-- parking_slot : one parking space inside a lot
-- status is the *physical* state right now (kept in sync by triggers).
-- ---------------------------------------------------------------------
CREATE TABLE parking_slot (
    slot_id      SERIAL       PRIMARY KEY,
    lot_id       INT          NOT NULL REFERENCES parking_lot(lot_id) ON DELETE CASCADE,
    slot_code    VARCHAR(10)  NOT NULL,                 -- e.g. "B1-07"
    floor_no     SMALLINT     NOT NULL DEFAULT 0,
    type_id      SMALLINT     NOT NULL REFERENCES vehicle_type(type_id),
    has_ev_charger BOOLEAN    NOT NULL DEFAULT FALSE,
    status       VARCHAR(12)  NOT NULL DEFAULT 'available'
                 CHECK (status IN ('available', 'occupied', 'maintenance')),
    UNIQUE (lot_id, slot_code)
);

CREATE INDEX idx_slot_lot_status ON parking_slot(lot_id, status);

-- ---------------------------------------------------------------------
-- sensor : IoT occupancy sensor installed in a slot (the "smart" part)
-- ---------------------------------------------------------------------
CREATE TABLE sensor (
    sensor_id      SERIAL       PRIMARY KEY,
    slot_id        INT          NOT NULL UNIQUE REFERENCES parking_slot(slot_id) ON DELETE CASCADE,
    serial_no      VARCHAR(30)  NOT NULL UNIQUE,
    installed_on   DATE         NOT NULL DEFAULT CURRENT_DATE,
    last_heartbeat TIMESTAMPTZ
);

-- sensor_event : raw readings pushed by sensors
CREATE TABLE sensor_event (
    event_id     BIGSERIAL    PRIMARY KEY,
    sensor_id    INT          NOT NULL REFERENCES sensor(sensor_id) ON DELETE CASCADE,
    event_time   TIMESTAMPTZ  NOT NULL DEFAULT now(),
    is_occupied  BOOLEAN      NOT NULL
);

CREATE INDEX idx_sensor_event_time ON sensor_event(sensor_id, event_time DESC);

-- ---------------------------------------------------------------------
-- reservation : a user books a slot for a future time window
-- The EXCLUDE constraint makes double-booking impossible at DB level.
-- ---------------------------------------------------------------------
CREATE TABLE reservation (
    reservation_id SERIAL       PRIMARY KEY,
    user_id        INT          NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    vehicle_id     INT          NOT NULL REFERENCES vehicle(vehicle_id) ON DELETE CASCADE,
    slot_id        INT          NOT NULL REFERENCES parking_slot(slot_id) ON DELETE CASCADE,
    start_time     TIMESTAMPTZ  NOT NULL,
    end_time       TIMESTAMPTZ  NOT NULL,
    status         VARCHAR(10)  NOT NULL DEFAULT 'confirmed'
                   CHECK (status IN ('confirmed', 'cancelled', 'completed', 'no_show')),
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CHECK (end_time > start_time),
    CHECK (end_time - start_time <= INTERVAL '24 hours'),
    CONSTRAINT no_double_booking EXCLUDE USING gist (
        -- one-value range: && on it means "same slot", using only core GiST
        -- (slot_id WITH = needs btree_gist, whose DLL Smart App Control blocks)
        int4range(slot_id, slot_id, '[]') WITH &&,
        tstzrange(start_time, end_time) WITH &&
    ) WHERE (status = 'confirmed')
);

CREATE INDEX idx_reservation_user ON reservation(user_id);

-- ---------------------------------------------------------------------
-- parking_session : a vehicle physically parked (entry -> exit)
-- ---------------------------------------------------------------------
CREATE TABLE parking_session (
    session_id     SERIAL       PRIMARY KEY,
    vehicle_id     INT          NOT NULL REFERENCES vehicle(vehicle_id),
    slot_id        INT          NOT NULL REFERENCES parking_slot(slot_id),
    reservation_id INT          UNIQUE REFERENCES reservation(reservation_id) ON DELETE SET NULL,
    entry_time     TIMESTAMPTZ  NOT NULL DEFAULT now(),
    exit_time      TIMESTAMPTZ,
    CHECK (exit_time IS NULL OR exit_time > entry_time)
);

-- A vehicle can be in only one place, and a slot can hold one vehicle.
CREATE UNIQUE INDEX uq_active_session_vehicle ON parking_session(vehicle_id) WHERE exit_time IS NULL;
CREATE UNIQUE INDEX uq_active_session_slot    ON parking_session(slot_id)    WHERE exit_time IS NULL;
CREATE INDEX idx_session_entry ON parking_session(entry_time);

-- =====================================================================
-- Functions & triggers owned by Module 2
-- =====================================================================

-- Can a vehicle of type v fit in a slot of type s?
CREATE OR REPLACE FUNCTION vehicle_fits_slot(p_vehicle_id INT, p_slot_id INT)
RETURNS BOOLEAN
LANGUAGE sql STABLE AS $$
    SELECT vt.size_rank <= st.size_rank
    FROM vehicle v
    JOIN vehicle_type vt ON vt.type_id = v.type_id
    JOIN parking_slot s  ON s.slot_id  = p_slot_id
    JOIN vehicle_type st ON st.type_id = s.type_id
    WHERE v.vehicle_id = p_vehicle_id;
$$;

-- Find free slots in a lot for a vehicle type and time window ---------
CREATE OR REPLACE FUNCTION find_available_slots(
    p_lot_id INT, p_type_id SMALLINT, p_start TIMESTAMPTZ, p_end TIMESTAMPTZ)
RETURNS TABLE (slot_id INT, slot_code VARCHAR, floor_no SMALLINT,
               slot_type VARCHAR, has_ev_charger BOOLEAN)
LANGUAGE sql STABLE AS $$
    SELECT s.slot_id, s.slot_code, s.floor_no, st.type_name, s.has_ev_charger
    FROM parking_slot s
    JOIN vehicle_type st ON st.type_id = s.type_id
    WHERE s.lot_id = p_lot_id
      AND s.status <> 'maintenance'
      AND st.size_rank >= (SELECT size_rank FROM vehicle_type WHERE type_id = p_type_id)
      -- not reserved in the window
      AND NOT EXISTS (
          SELECT 1 FROM reservation r
          WHERE r.slot_id = s.slot_id AND r.status = 'confirmed'
            AND tstzrange(r.start_time, r.end_time) && tstzrange(p_start, p_end))
      -- not physically occupied now if the window starts now-ish
      AND NOT (s.status = 'occupied' AND p_start < now() + INTERVAL '1 hour')
    ORDER BY st.size_rank, s.floor_no, s.slot_code;
$$;

-- Validate a reservation before insert --------------------------------
CREATE OR REPLACE FUNCTION trg_reservation_validate()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM vehicle
                   WHERE vehicle_id = NEW.vehicle_id AND owner_id = NEW.user_id) THEN
        RAISE EXCEPTION 'Vehicle % does not belong to user %', NEW.vehicle_id, NEW.user_id;
    END IF;

    IF NOT vehicle_fits_slot(NEW.vehicle_id, NEW.slot_id) THEN
        RAISE EXCEPTION 'Vehicle % is too large for slot %', NEW.vehicle_id, NEW.slot_id;
    END IF;

    IF (SELECT status FROM parking_slot WHERE slot_id = NEW.slot_id) = 'maintenance' THEN
        RAISE EXCEPTION 'Slot % is under maintenance', NEW.slot_id;
    END IF;

    IF TG_OP = 'INSERT' AND NEW.start_time < now() - INTERVAL '5 minutes'
       AND NEW.status = 'confirmed' THEN
        RAISE EXCEPTION 'Reservation cannot start in the past';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER reservation_validate
BEFORE INSERT ON reservation
FOR EACH ROW EXECUTE FUNCTION trg_reservation_validate();

-- Validate a session before insert (vehicle fits, slot usable) --------
CREATE OR REPLACE FUNCTION trg_session_validate()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
DECLARE
    v_status VARCHAR;
BEGIN
    IF NOT vehicle_fits_slot(NEW.vehicle_id, NEW.slot_id) THEN
        RAISE EXCEPTION 'Vehicle % is too large for slot %', NEW.vehicle_id, NEW.slot_id;
    END IF;

    IF NEW.exit_time IS NULL THEN
        SELECT status INTO v_status FROM parking_slot WHERE slot_id = NEW.slot_id;
        IF v_status <> 'available' THEN
            RAISE EXCEPTION 'Slot % is not available (status: %)', NEW.slot_id, v_status;
        END IF;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER session_validate
BEFORE INSERT ON parking_session
FOR EACH ROW EXECUTE FUNCTION trg_session_validate();

-- Keep slot.status in sync when a car enters --------------------------
CREATE OR REPLACE FUNCTION trg_session_entry()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.exit_time IS NULL THEN
        UPDATE parking_slot SET status = 'occupied' WHERE slot_id = NEW.slot_id;
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER session_entry
AFTER INSERT ON parking_session
FOR EACH ROW EXECUTE FUNCTION trg_session_entry();

-- Sensor reading -> update slot status & heartbeat --------------------
CREATE OR REPLACE FUNCTION trg_sensor_event()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
DECLARE
    v_slot INT;
BEGIN
    UPDATE sensor SET last_heartbeat = NEW.event_time
    WHERE sensor_id = NEW.sensor_id
    RETURNING slot_id INTO v_slot;

    UPDATE parking_slot
    SET status = CASE WHEN NEW.is_occupied THEN 'occupied' ELSE 'available' END
    WHERE slot_id = v_slot AND status <> 'maintenance';
    RETURN NEW;
END;
$$;

CREATE TRIGGER sensor_event_sync
AFTER INSERT ON sensor_event
FOR EACH ROW EXECUTE FUNCTION trg_sensor_event();

-- Stored procedure: check a vehicle in (with or without reservation) --
CREATE OR REPLACE PROCEDURE check_in(
    p_plate TEXT, p_slot_id INT, INOUT p_session_id INT DEFAULT NULL)
LANGUAGE plpgsql AS $$
DECLARE
    v_vehicle INT;
    v_res     INT;
BEGIN
    SELECT vehicle_id INTO v_vehicle FROM vehicle WHERE plate_no = upper(p_plate);
    IF v_vehicle IS NULL THEN
        RAISE EXCEPTION 'Unknown vehicle plate %', p_plate;
    END IF;

    -- use a matching reservation if one exists (arrive up to 30 min early)
    SELECT reservation_id INTO v_res
    FROM reservation
    WHERE vehicle_id = v_vehicle AND slot_id = p_slot_id AND status = 'confirmed'
      AND now() BETWEEN start_time - INTERVAL '30 minutes' AND end_time
    LIMIT 1;

    -- someone else's reservation blocks this slot right now
    IF v_res IS NULL AND EXISTS (
        SELECT 1 FROM reservation
        WHERE slot_id = p_slot_id AND status = 'confirmed'
          AND now() BETWEEN start_time - INTERVAL '30 minutes' AND end_time) THEN
        RAISE EXCEPTION 'Slot % is reserved by another user right now', p_slot_id;
    END IF;

    INSERT INTO parking_session(vehicle_id, slot_id, reservation_id)
    VALUES (v_vehicle, p_slot_id, v_res)
    RETURNING session_id INTO p_session_id;

    IF v_res IS NOT NULL THEN
        UPDATE reservation SET status = 'completed' WHERE reservation_id = v_res;
    END IF;
END;
$$;

-- Mark old confirmed reservations nobody used as no-shows -------------
CREATE OR REPLACE FUNCTION mark_no_shows()
RETURNS INT
LANGUAGE plpgsql AS $$
DECLARE
    n INT;
BEGIN
    UPDATE reservation r SET status = 'no_show'
    WHERE r.status = 'confirmed' AND r.end_time < now()
      AND NOT EXISTS (SELECT 1 FROM parking_session ps WHERE ps.reservation_id = r.reservation_id);
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END;
$$;
