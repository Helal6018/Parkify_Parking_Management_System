-- =====================================================================
-- Parkify - Smart Parking Management System
-- 04_seed_data.sql : sample data for demo & testing
-- Demo password for every account:  parkify123
-- =====================================================================

SELECT setseed(0.42);   -- repeatable random data

-- Vehicle types ------------------------------------------------------
INSERT INTO vehicle_type(type_name, size_rank) VALUES
    ('Motorbike', 1),
    ('Car',       2),
    ('SUV',       3);

-- Users --------------------------------------------------------------
SELECT register_user('System Admin',   'admin@parkify.local',    '+880 1700-000001', 'parkify123', 'admin');
SELECT register_user('Lot Operator',   'operator@parkify.local', '+880 1700-000002', 'parkify123', 'operator');
SELECT register_user('Ayesha Rahman',  'ayesha@example.com',     '+880 1711-111111', 'parkify123');
SELECT register_user('Tanvir Hasan',   'tanvir@example.com',     '+880 1722-222222', 'parkify123');
SELECT register_user('Nusrat Jahan',   'nusrat@example.com',     '+880 1733-333333', 'parkify123');
SELECT register_user('Rafiq Islam',    'rafiq@example.com',      '+880 1744-444444', 'parkify123');
SELECT register_user('Farhana Akter',  'farhana@example.com',    '+880 1755-555555', 'parkify123');
SELECT register_user('Imran Hossain',  'imran@example.com',      '+880 1766-666666', 'parkify123');
SELECT register_user('Sadia Karim',    'sadia@example.com',      '+880 1777-777777', 'parkify123');
SELECT register_user('Mahmud Chowdhury','mahmud@example.com',    '+880 1788-888888', 'parkify123');

-- Vehicles -----------------------------------------------------------
INSERT INTO vehicle(owner_id, type_id, plate_no, make, model, color, is_electric) VALUES
    (3,  2, 'DHA-GA-1234', 'Toyota',  'Axio',     'White',  FALSE),
    (3,  1, 'DHA-HA-5521', 'Honda',   'CB150',    'Black',  FALSE),
    (4,  3, 'DHA-GHA-778', 'Toyota',  'Prado',    'Silver', FALSE),
    (5,  2, 'DHA-KA-9001', 'Nissan',  'Leaf',     'Blue',   TRUE),
    (6,  2, 'CTG-GA-4412', 'Honda',   'Civic',    'Red',    FALSE),
    (7,  1, 'DHA-LA-3030', 'Yamaha',  'FZ',       'Blue',   FALSE),
    (8,  3, 'DHA-GHA-120', 'Mitsubishi','Pajero', 'Black',  FALSE),
    (9,  2, 'DHA-GA-8080', 'Suzuki',  'Swift',    'Grey',   FALSE),
    (10, 2, 'DHA-GA-6262', 'Toyota',  'Corolla',  'White',  FALSE),
    (10, 3, 'DHA-GHA-999', 'Hyundai', 'Tucson',   'Green',  FALSE),
    (4,  2, 'DHA-KA-1111', 'Tesla',   'Model 3',  'White',  TRUE),
    (6,  1, 'CTG-LA-0707', 'Bajaj',   'Pulsar',   'Red',    FALSE);

-- Parking lots -------------------------------------------------------
INSERT INTO parking_lot(name, address, city, latitude, longitude, total_floors, open_time, close_time, manager_id) VALUES
    ('City Centre Plaza',  '12 Main Road',        'Dhaka',      23.810300, 90.412500, 2, '06:00', '23:59', 2),
    ('University Gate',    '45 Campus Avenue',    'Dhaka',      23.728000, 90.398000, 1, '00:00', '23:59', 2),
    ('Harbour Mall',       '8 Port Link Road',    'Chattogram', 22.356900, 91.783200, 2, '08:00', '22:00', 2);

-- Slots: generated per lot / floor ----------------------------------
-- City Centre Plaza: 2 floors x 10 slots
INSERT INTO parking_slot(lot_id, slot_code, floor_no, type_id, has_ev_charger)
SELECT 1,
       'F' || f || '-' || lpad(n::TEXT, 2, '0'),
       f,
       CASE WHEN n <= 2 THEN 1 WHEN n >= 9 THEN 3 ELSE 2 END,
       (f = 0 AND n IN (3, 4))
FROM generate_series(0, 1) f, generate_series(1, 10) n;

-- University Gate: 1 floor x 12 slots (many bike slots)
INSERT INTO parking_slot(lot_id, slot_code, floor_no, type_id, has_ev_charger)
SELECT 2,
       'G-' || lpad(n::TEXT, 2, '0'),
       0,
       CASE WHEN n <= 5 THEN 1 WHEN n = 12 THEN 3 ELSE 2 END,
       (n = 6)
FROM generate_series(1, 12) n;

-- Harbour Mall: 2 floors x 8 slots
INSERT INTO parking_slot(lot_id, slot_code, floor_no, type_id, has_ev_charger)
SELECT 3,
       'H' || f || '-' || lpad(n::TEXT, 2, '0'),
       f,
       CASE WHEN n = 1 THEN 1 WHEN n >= 7 THEN 3 ELSE 2 END,
       (f = 1 AND n = 2)
FROM generate_series(0, 1) f, generate_series(1, 8) n;

-- One slot under maintenance
UPDATE parking_slot SET status = 'maintenance' WHERE lot_id = 3 AND slot_code = 'H1-08';

-- One sensor per slot ----------------------------------------------
INSERT INTO sensor(slot_id, serial_no, installed_on, last_heartbeat)
SELECT slot_id, 'SNS-' || lpad(slot_id::TEXT, 4, '0'), DATE '2026-01-15', now() - INTERVAL '2 minutes'
FROM parking_slot;

-- Tariffs (per hour / daily cap) -------------------------------------
INSERT INTO tariff(lot_id, type_id, rate_per_hour, daily_max, overstay_pct) VALUES
    (1, 1, 20,  150, 50), (1, 2, 50,  400, 50), (1, 3, 70,  550, 50),
    (2, 1, 10,   80, 25), (2, 2, 30,  200, 25), (2, 3, 40,  280, 25),
    (3, 1, 15,  120, 50), (3, 2, 40,  320, 50), (3, 3, 60,  480, 50);

-- Historical sessions (last 30 days) ----------------------------------
-- Each vehicle gets random visits to compatible slots.
INSERT INTO parking_session(vehicle_id, slot_id, entry_time, exit_time)
SELECT h.vehicle_id, h.slot_id, h.entry_time,
       h.entry_time + (INTERVAL '20 minutes' + random() * INTERVAL '6 hours')
FROM (
    SELECT v.vehicle_id,
           (SELECT s.slot_id
            FROM parking_slot s
            JOIN vehicle_type st ON st.type_id = s.type_id
            WHERE st.size_rank >= vt.size_rank AND s.status <> 'maintenance'
              AND g > 0                                   -- re-evaluate per row
            ORDER BY random() LIMIT 1)                     AS slot_id,
           date_trunc('day', now() - INTERVAL '30 days')
             + (g * INTERVAL '1 day')
             + ((7 + floor(random() * 13)) * INTERVAL '1 hour')
             + (floor(random() * 60) * INTERVAL '1 minute') AS entry_time
    FROM vehicle v
    JOIN vehicle_type vt ON vt.type_id = v.type_id
    CROSS JOIN generate_series(1, 30) g
    WHERE random() < 0.75
) h
WHERE h.entry_time < now() - INTERVAL '8 hours';

-- Bills for history, most of them paid
INSERT INTO payment(session_id, amount, method, status, created_at, paid_at)
SELECT ps.session_id,
       calculate_fee(ps.session_id),
       m.method,
       'paid',
       ps.exit_time,
       ps.exit_time + INTERVAL '1 minute'
FROM parking_session ps
CROSS JOIN LATERAL (
    SELECT (ARRAY['cash','card','mobile','wallet'])[1 + floor(random() * 4)::INT] AS method
    WHERE ps.session_id > 0
) m
WHERE ps.exit_time IS NOT NULL;

-- A few left unpaid
UPDATE payment SET status = 'pending', method = NULL, paid_at = NULL
WHERE payment_id IN (SELECT payment_id FROM payment ORDER BY payment_id DESC LIMIT 4);

-- Vehicles parked right now (triggers mark slots occupied) ------------
INSERT INTO parking_session(vehicle_id, slot_id, entry_time) VALUES
    (1,  (SELECT slot_id FROM parking_slot WHERE lot_id = 1 AND slot_code = 'F0-05'), now() - INTERVAL '2 hours 10 minutes'),
    (3,  (SELECT slot_id FROM parking_slot WHERE lot_id = 1 AND slot_code = 'F0-09'), now() - INTERVAL '45 minutes'),
    (6,  (SELECT slot_id FROM parking_slot WHERE lot_id = 2 AND slot_code = 'G-01'),  now() - INTERVAL '3 hours'),
    (8,  (SELECT slot_id FROM parking_slot WHERE lot_id = 2 AND slot_code = 'G-07'),  now() - INTERVAL '25 minutes'),
    (5,  (SELECT slot_id FROM parking_slot WHERE lot_id = 3 AND slot_code = 'H0-03'), now() - INTERVAL '1 hour 30 minutes'),
    (7,  (SELECT slot_id FROM parking_slot WHERE lot_id = 1 AND slot_code = 'F1-10'), now() - INTERVAL '5 hours');

-- Upcoming reservations ----------------------------------------------
INSERT INTO reservation(user_id, vehicle_id, slot_id, start_time, end_time) VALUES
    (5, 4,  (SELECT slot_id FROM parking_slot WHERE lot_id = 1 AND slot_code = 'F0-03'),
        date_trunc('hour', now()) + INTERVAL '3 hours', date_trunc('hour', now()) + INTERVAL '5 hours'),
    (9, 8,  (SELECT slot_id FROM parking_slot WHERE lot_id = 2 AND slot_code = 'G-08'),
        date_trunc('hour', now()) + INTERVAL '1 day',   date_trunc('hour', now()) + INTERVAL '1 day 2 hours'),
    (10, 10, (SELECT slot_id FROM parking_slot WHERE lot_id = 3 AND slot_code = 'H0-07'),
        date_trunc('hour', now()) + INTERVAL '2 hours', date_trunc('hour', now()) + INTERVAL '4 hours');

REFRESH MATERIALIZED VIEW mv_daily_revenue;
