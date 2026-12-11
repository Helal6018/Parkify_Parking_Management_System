-- =====================================================================
-- Parkify - 05_sample_queries.sql
-- Demo queries for the viva / presentation, grouped by module owner.
-- =====================================================================

-- ============ MODULE 1 (Member 1) : Users & Vehicles =================

-- Q1. Every user with how many vehicles they own (LEFT JOIN + GROUP BY)
SELECT u.full_name, u.role, COUNT(v.vehicle_id) AS vehicles
FROM app_user u
LEFT JOIN vehicle v ON v.owner_id = u.user_id
GROUP BY u.user_id, u.full_name, u.role
ORDER BY vehicles DESC, u.full_name;

-- Q2. Users who own more than one vehicle (HAVING)
SELECT u.full_name, string_agg(v.plate_no, ', ' ORDER BY v.plate_no) AS plates
FROM app_user u JOIN vehicle v ON v.owner_id = u.user_id
GROUP BY u.user_id, u.full_name
HAVING COUNT(*) > 1;

-- Q3. Electric vehicle owners and the EV-charger slots they could use
SELECT v.plate_no, u.full_name, l.name AS lot, s.slot_code
FROM vehicle v
JOIN app_user u     ON u.user_id = v.owner_id
JOIN parking_slot s ON s.has_ev_charger
JOIN parking_lot l  ON l.lot_id = s.lot_id
WHERE v.is_electric AND vehicle_fits_slot(v.vehicle_id, s.slot_id)
ORDER BY v.plate_no, l.name;

-- Q4. Login check (salted, iterated SHA-256)
SELECT check_login('ayesha@example.com', 'parkify123') AS valid_login,
       check_login('ayesha@example.com', 'wrong')      AS invalid_login;

-- ====== MODULE 2 (Member 2) : Lots, Slots, Reservations, Sessions ====

-- Q5. Free Car-compatible slots in City Centre Plaza for the next 2 hours
SELECT * FROM find_available_slots(1, 2::smallint, now(), now() + INTERVAL '2 hours');

-- Q6. Slots never used in the last 30 days (NOT EXISTS)
SELECT l.name, s.slot_code
FROM parking_slot s JOIN parking_lot l USING (lot_id)
WHERE NOT EXISTS (SELECT 1 FROM parking_session ps
                  WHERE ps.slot_id = s.slot_id
                    AND ps.entry_time > now() - INTERVAL '30 days');

-- Q7. Busiest slot in each lot (window function + DISTINCT ON)
SELECT DISTINCT ON (l.lot_id) l.name, s.slot_code, COUNT(*) AS uses
FROM parking_session ps
JOIN parking_slot s ON s.slot_id = ps.slot_id
JOIN parking_lot l  ON l.lot_id = s.lot_id
GROUP BY l.lot_id, l.name, s.slot_code
ORDER BY l.lot_id, uses DESC;

-- Q8. Upcoming reservations with time until start
SELECT r.reservation_id, u.full_name, v.plate_no, s.slot_code,
       r.start_time, r.start_time - now() AS starts_in
FROM reservation r
JOIN app_user u     USING (user_id)
JOIN vehicle v      USING (vehicle_id)
JOIN parking_slot s USING (slot_id)
WHERE r.status = 'confirmed' AND r.start_time > now()
ORDER BY r.start_time;

-- Q9. Sensors that have not reported in 10 minutes (possible fault)
SELECT se.serial_no, l.name, s.slot_code, se.last_heartbeat
FROM sensor se JOIN parking_slot s USING (slot_id) JOIN parking_lot l USING (lot_id)
WHERE se.last_heartbeat < now() - INTERVAL '10 minutes' OR se.last_heartbeat IS NULL;

-- ======== MODULE 3 (Member 3) : Billing & Reports ====================

-- Q10. Live occupancy (view)
SELECT * FROM v_lot_occupancy ORDER BY occupancy_pct DESC;

-- Q11. Revenue per lot per payment method (CROSSTAB-style with FILTER)
SELECT l.name,
       SUM(p.amount) FILTER (WHERE p.method = 'cash')   AS cash,
       SUM(p.amount) FILTER (WHERE p.method = 'card')   AS card,
       SUM(p.amount) FILTER (WHERE p.method = 'mobile') AS mobile,
       SUM(p.amount) FILTER (WHERE p.method = 'wallet') AS wallet,
       SUM(p.amount)                                    AS total
FROM payment p
JOIN parking_session ps USING (session_id)
JOIN parking_slot s ON s.slot_id = ps.slot_id
JOIN parking_lot l  ON l.lot_id = s.lot_id
WHERE p.status = 'paid'
GROUP BY ROLLUP (l.name)
ORDER BY l.name NULLS LAST;

-- Q12. Daily revenue with 7-day moving average (window frame)
SELECT day, SUM(revenue) AS revenue,
       ROUND(AVG(SUM(revenue)) OVER (ORDER BY day ROWS BETWEEN 6 PRECEDING AND CURRENT ROW), 2) AS avg_7d
FROM mv_daily_revenue
GROUP BY day
ORDER BY day;

-- Q13. Peak hours
SELECT * FROM v_peak_hours ORDER BY busy_rank LIMIT 5;

-- Q14. Customers who spent above the average customer (subquery / CTE)
WITH spend AS (
    SELECT user_id, full_name, SUM(amount) AS total
    FROM v_user_history WHERE payment_status = 'paid'
    GROUP BY user_id, full_name
)
SELECT full_name, total
FROM spend
WHERE total > (SELECT AVG(total) FROM spend)
ORDER BY total DESC;

-- Q15. Outstanding (unpaid) bills
SELECT p.payment_id, v.plate_no, u.full_name, p.amount, p.created_at
FROM payment p
JOIN parking_session ps USING (session_id)
JOIN vehicle v ON v.vehicle_id = ps.vehicle_id
JOIN app_user u ON u.user_id = v.owner_id
WHERE p.status = 'pending'
ORDER BY p.created_at;
