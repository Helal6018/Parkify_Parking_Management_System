-- =====================================================================
-- Parkify - Smart Parking Management System
-- MODULE 3 : Tariffs, Payments, Audit Log, Reports  (Owner: Member 3)
-- ---------------------------------------------------------------------
-- Tables : tariff, payment, slot_status_log
-- Concepts shown : business-rule functions, AFTER UPDATE triggers,
--          audit logging, views, materialized view, window functions,
--          transactions inside procedures
-- =====================================================================

-- ---------------------------------------------------------------------
-- tariff : price per hour for each vehicle type in each lot
-- ---------------------------------------------------------------------
CREATE TABLE tariff (
    tariff_id      SERIAL         PRIMARY KEY,
    lot_id         INT            NOT NULL REFERENCES parking_lot(lot_id) ON DELETE CASCADE,
    type_id        SMALLINT       NOT NULL REFERENCES vehicle_type(type_id),
    rate_per_hour  NUMERIC(8,2)   NOT NULL CHECK (rate_per_hour >= 0),
    daily_max      NUMERIC(8,2)   NOT NULL CHECK (daily_max >= 0),
    overstay_pct   NUMERIC(5,2)   NOT NULL DEFAULT 50 CHECK (overstay_pct BETWEEN 0 AND 500),
    UNIQUE (lot_id, type_id),
    CHECK (daily_max >= rate_per_hour)
);

-- ---------------------------------------------------------------------
-- payment : one payment per completed session
-- ---------------------------------------------------------------------
CREATE TABLE payment (
    payment_id   SERIAL        PRIMARY KEY,
    session_id   INT           NOT NULL UNIQUE REFERENCES parking_session(session_id) ON DELETE CASCADE,
    amount       NUMERIC(10,2) NOT NULL CHECK (amount >= 0),
    method       VARCHAR(10)   CHECK (method IN ('cash', 'card', 'mobile', 'wallet')),
    status       VARCHAR(10)   NOT NULL DEFAULT 'pending'
                 CHECK (status IN ('pending', 'paid', 'refunded')),
    created_at   TIMESTAMPTZ   NOT NULL DEFAULT now(),
    paid_at      TIMESTAMPTZ,
    CHECK ((status = 'paid') = (paid_at IS NOT NULL) OR status = 'refunded'),
    CHECK (status = 'pending' OR method IS NOT NULL)
);

CREATE INDEX idx_payment_status ON payment(status);

-- ---------------------------------------------------------------------
-- slot_status_log : audit trail of every slot status change
-- ---------------------------------------------------------------------
CREATE TABLE slot_status_log (
    log_id      BIGSERIAL    PRIMARY KEY,
    slot_id     INT          NOT NULL REFERENCES parking_slot(slot_id) ON DELETE CASCADE,
    old_status  VARCHAR(12),
    new_status  VARCHAR(12)  NOT NULL,
    changed_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    changed_by  TEXT         NOT NULL DEFAULT current_user
);

-- =====================================================================
-- Functions
-- =====================================================================

-- Fee for a session:
--   billable hours = ceil(duration), minimum 1
--   base           = min(hours * rate, ceil(hours/24) * daily_max)
--   overstay       = hours past reservation end * rate * overstay_pct%
CREATE OR REPLACE FUNCTION calculate_fee(p_session_id INT, p_exit TIMESTAMPTZ DEFAULT NULL)
RETURNS NUMERIC
LANGUAGE plpgsql STABLE AS $$
DECLARE
    s        RECORD;
    t        RECORD;
    v_exit   TIMESTAMPTZ;
    v_hours  INT;
    v_over   INT := 0;
    v_res_end TIMESTAMPTZ;
    v_base   NUMERIC;
BEGIN
    SELECT ps.*, v.type_id AS vtype, sl.lot_id
      INTO s
    FROM parking_session ps
    JOIN vehicle v       ON v.vehicle_id = ps.vehicle_id
    JOIN parking_slot sl ON sl.slot_id   = ps.slot_id
    WHERE ps.session_id = p_session_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Session % not found', p_session_id;
    END IF;

    SELECT * INTO t FROM tariff WHERE lot_id = s.lot_id AND type_id = s.vtype;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'No tariff for lot % / vehicle type %', s.lot_id, s.vtype;
    END IF;

    v_exit  := COALESCE(p_exit, s.exit_time, now());
    v_hours := GREATEST(1, CEIL(EXTRACT(EPOCH FROM (v_exit - s.entry_time)) / 3600.0)::INT);
    v_base  := LEAST(v_hours * t.rate_per_hour, CEIL(v_hours / 24.0) * t.daily_max);

    IF s.reservation_id IS NOT NULL THEN
        SELECT end_time INTO v_res_end FROM reservation WHERE reservation_id = s.reservation_id;
        IF v_exit > v_res_end THEN
            v_over := CEIL(EXTRACT(EPOCH FROM (v_exit - v_res_end)) / 3600.0)::INT;
        END IF;
    END IF;

    RETURN ROUND(v_base + v_over * t.rate_per_hour * t.overstay_pct / 100.0, 2);
END;
$$;

-- =====================================================================
-- Triggers
-- =====================================================================

-- When exit_time is set: free the slot and raise a pending payment
CREATE OR REPLACE FUNCTION trg_session_exit()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    IF OLD.exit_time IS NULL AND NEW.exit_time IS NOT NULL THEN
        UPDATE parking_slot SET status = 'available'
        WHERE slot_id = NEW.slot_id AND status = 'occupied';

        INSERT INTO payment(session_id, amount)
        VALUES (NEW.session_id, calculate_fee(NEW.session_id, NEW.exit_time));
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER session_exit
AFTER UPDATE OF exit_time ON parking_session
FOR EACH ROW EXECUTE FUNCTION trg_session_exit();

-- Audit every slot status change
CREATE OR REPLACE FUNCTION trg_slot_audit()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'INSERT' OR OLD.status IS DISTINCT FROM NEW.status THEN
        INSERT INTO slot_status_log(slot_id, old_status, new_status)
        VALUES (NEW.slot_id, CASE WHEN TG_OP = 'UPDATE' THEN OLD.status END, NEW.status);
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER slot_audit
AFTER INSERT OR UPDATE OF status ON parking_slot
FOR EACH ROW EXECUTE FUNCTION trg_slot_audit();

-- Stamp paid_at automatically
CREATE OR REPLACE FUNCTION trg_payment_paid()
RETURNS TRIGGER
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.status = 'paid' AND OLD.status <> 'paid' THEN
        NEW.paid_at := COALESCE(NEW.paid_at, now());
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER payment_paid
BEFORE UPDATE OF status ON payment
FOR EACH ROW EXECUTE FUNCTION trg_payment_paid();

-- =====================================================================
-- Procedures
-- =====================================================================

-- Check a vehicle out, returns session id and fee
CREATE OR REPLACE PROCEDURE check_out(
    p_plate TEXT, INOUT p_session_id INT DEFAULT NULL, INOUT p_amount NUMERIC DEFAULT NULL)
LANGUAGE plpgsql AS $$
BEGIN
    SELECT ps.session_id INTO p_session_id
    FROM parking_session ps
    JOIN vehicle v ON v.vehicle_id = ps.vehicle_id
    WHERE v.plate_no = upper(p_plate) AND ps.exit_time IS NULL;

    IF p_session_id IS NULL THEN
        RAISE EXCEPTION 'Vehicle % is not currently parked', p_plate;
    END IF;

    UPDATE parking_session SET exit_time = now() WHERE session_id = p_session_id;
    SELECT amount INTO p_amount FROM payment WHERE session_id = p_session_id;
END;
$$;

-- Pay a pending bill
CREATE OR REPLACE PROCEDURE pay_bill(p_payment_id INT, p_method TEXT)
LANGUAGE plpgsql AS $$
BEGIN
    UPDATE payment SET status = 'paid', method = p_method
    WHERE payment_id = p_payment_id AND status = 'pending';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Payment % is not pending', p_payment_id;
    END IF;
END;
$$;

-- =====================================================================
-- Views (reports)
-- =====================================================================

-- Live occupancy per lot
CREATE OR REPLACE VIEW v_lot_occupancy AS
SELECT l.lot_id,
       l.name,
       l.city,
       COUNT(s.slot_id)                                         AS total_slots,
       COUNT(*) FILTER (WHERE s.status = 'occupied')            AS occupied,
       COUNT(*) FILTER (WHERE s.status = 'available')           AS available,
       COUNT(*) FILTER (WHERE s.status = 'maintenance')         AS maintenance,
       ROUND(100.0 * COUNT(*) FILTER (WHERE s.status = 'occupied')
             / NULLIF(COUNT(s.slot_id), 0), 1)                  AS occupancy_pct
FROM parking_lot l
LEFT JOIN parking_slot s ON s.lot_id = l.lot_id
GROUP BY l.lot_id, l.name, l.city;

-- Vehicles parked right now, with a running fee estimate
CREATE OR REPLACE VIEW v_active_sessions AS
SELECT ps.session_id,
       v.plate_no,
       vt.type_name,
       u.full_name                         AS owner,
       l.name                              AS lot,
       s.slot_code,
       ps.entry_time,
       now() - ps.entry_time               AS parked_for,
       calculate_fee(ps.session_id)        AS fee_so_far,
       ps.reservation_id IS NOT NULL       AS reserved
FROM parking_session ps
JOIN vehicle v       ON v.vehicle_id = ps.vehicle_id
JOIN vehicle_type vt ON vt.type_id   = v.type_id
JOIN app_user u      ON u.user_id    = v.owner_id
JOIN parking_slot s  ON s.slot_id    = ps.slot_id
JOIN parking_lot l   ON l.lot_id     = s.lot_id
WHERE ps.exit_time IS NULL;

-- Full parking history per user
CREATE OR REPLACE VIEW v_user_history AS
SELECT u.user_id,
       u.full_name,
       v.plate_no,
       l.name          AS lot,
       s.slot_code,
       ps.entry_time,
       ps.exit_time,
       p.amount,
       p.status        AS payment_status
FROM parking_session ps
JOIN vehicle v       ON v.vehicle_id = ps.vehicle_id
JOIN app_user u      ON u.user_id    = v.owner_id
JOIN parking_slot s  ON s.slot_id    = ps.slot_id
JOIN parking_lot l   ON l.lot_id     = s.lot_id
LEFT JOIN payment p  ON p.session_id = ps.session_id;

-- Daily revenue per lot (materialized for fast dashboards)
CREATE MATERIALIZED VIEW mv_daily_revenue AS
SELECT l.lot_id,
       l.name                         AS lot,
       date_trunc('day', p.paid_at)::DATE AS day,
       COUNT(*)                       AS payments,
       SUM(p.amount)                  AS revenue
FROM payment p
JOIN parking_session ps ON ps.session_id = p.session_id
JOIN parking_slot s     ON s.slot_id     = ps.slot_id
JOIN parking_lot l      ON l.lot_id      = s.lot_id
WHERE p.status = 'paid'
GROUP BY l.lot_id, l.name, date_trunc('day', p.paid_at)::DATE
WITH NO DATA;

CREATE UNIQUE INDEX uq_mv_daily_revenue ON mv_daily_revenue(lot_id, day);

-- Peak hours: average number of entries per hour of day
CREATE OR REPLACE VIEW v_peak_hours AS
SELECT EXTRACT(HOUR FROM entry_time)::INT AS hour_of_day,
       COUNT(*)                          AS entries,
       RANK() OVER (ORDER BY COUNT(*) DESC) AS busy_rank
FROM parking_session
GROUP BY 1;
