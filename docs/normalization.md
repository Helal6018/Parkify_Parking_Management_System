# Parkify – Normalization (1NF → 3NF → BCNF)

## 1. Starting point: one unnormalized "parking record"

Before design, a paper parking register holds everything in one row:

```
PARKING_RECORD(
  ticket_no, entry_time, exit_time,
  plate_no, vehicle_type, make, model, color,
  owner_name, owner_email, owner_phone,
  lot_name, lot_address, lot_city, slot_code, floor_no, slot_type,
  rate_per_hour, daily_max,
  amount, pay_method, pay_status,
  reservations{res_start, res_end, res_status}   <- repeating group
)
```

Problems:
- **Update anomaly:** a user's phone is stored on every ticket, so changing it means editing many rows.
- **Insert anomaly:** you can't add a new lot or slot until some car parks there.
- **Delete anomaly:** deleting a user's last ticket loses the user, their vehicle and possibly the lot details.
- **Repeating group:** one record can carry several reservations.

## 2. Functional dependencies

| # | Functional dependency |
|---|---|
| FD1 | `ticket_no → entry_time, exit_time, plate_no, lot_name, slot_code` |
| FD2 | `plate_no → vehicle_type, make, model, color, owner_email` |
| FD3 | `owner_email → owner_name, owner_phone` |
| FD4 | `lot_name → lot_address, lot_city` |
| FD5 | `(lot_name, slot_code) → floor_no, slot_type` |
| FD6 | `(lot_name, vehicle_type) → rate_per_hour, daily_max` |
| FD7 | `ticket_no → amount, pay_method, pay_status` |
| FD8 | `vehicle_type → size_rank` |

## 3. First Normal Form (1NF)

*Rule: atomic values, no repeating groups, a primary key.*

- Move the repeating `reservations{…}` group into its own relation, `RESERVATION(res_id, plate_no, lot_name, slot_code, res_start, res_end, res_status)`.
- Every attribute is now atomic. For example, the address is one string and the name isn't split across lists.
- Key of the main relation: `ticket_no`.

## 4. Second Normal Form (2NF)

*Rule: 1NF, plus no non-key attribute depends on part of a composite key.*

The main relation has a single-attribute key (`ticket_no`), so it can't have partial dependencies. Combining the slot and tariff data does create a composite-key relation, though:

`SLOT_TARIFF(lot_name, slot_code, vehicle_type, floor_no, rate_per_hour, …)` with key `(lot_name, slot_code, vehicle_type)`
- `floor_no` depends only on `(lot_name, slot_code)` (FD5). That's a **partial dependency**.
- `rate_per_hour` depends only on `(lot_name, vehicle_type)` (FD6). That's another **partial dependency**.

Decompose:
- `PARKING_SLOT(lot_name, slot_code, floor_no, slot_type)`
- `TARIFF(lot_name, vehicle_type, rate_per_hour, daily_max)`

## 5. Third Normal Form (3NF)

*Rule: 2NF, plus no transitive dependency (non-key → non-key).*

There are transitive chains in the ticket relation:

- `ticket_no → plate_no → owner_email → owner_name, owner_phone` (FD1, FD2, FD3)
- `ticket_no → lot_name → lot_address, lot_city` (FD1, FD4)
- `ticket_no → amount, pay_method, pay_status`. This is a direct dependency, but payment is a separate real-world event with its own lifecycle, so it gets its own relation.

Decompose each determinant into its own relation, using surrogate keys:

| Relation | Key | Came from |
|---|---|---|
| `app_user(user_id, full_name, email, phone, …)` | user_id (email UNIQUE) | FD3 |
| `vehicle(vehicle_id, owner_id, type_id, plate_no, make, model, color)` | vehicle_id (plate_no UNIQUE) | FD2 |
| `vehicle_type(type_id, type_name, size_rank)` | type_id | FD8 |
| `parking_lot(lot_id, name, address, city, …)` | lot_id (name UNIQUE) | FD4 |
| `parking_slot(slot_id, lot_id, slot_code, floor_no, type_id, …)` | slot_id; UNIQUE(lot_id, slot_code) | FD5 |
| `tariff(tariff_id, lot_id, type_id, rate_per_hour, daily_max, overstay_pct)` | tariff_id; UNIQUE(lot_id, type_id) | FD6 |
| `parking_session(session_id, vehicle_id, slot_id, reservation_id, entry_time, exit_time)` | session_id | FD1 |
| `payment(payment_id, session_id, amount, method, status, paid_at)` | payment_id; session_id UNIQUE | FD7 |
| `reservation(reservation_id, user_id, vehicle_id, slot_id, start_time, end_time, status)` | reservation_id | 1NF step |

`sensor`, `sensor_event` and `slot_status_log` were designed fresh, and each has a single key that determines every attribute.

## 6. Boyce–Codd Normal Form (BCNF)

*Rule: for every non-trivial FD X → Y, X is a superkey.*

We check every relation's determinants against its candidate keys:

| Relation | Determinants | Candidate keys | BCNF? |
|---|---|---|---|
| app_user | user_id, email | {user_id}, {email} | ✅ |
| vehicle_type | type_id, type_name, size_rank | each is a key | ✅ |
| vehicle | vehicle_id, plate_no | {vehicle_id}, {plate_no} | ✅ |
| parking_lot | lot_id, name | {lot_id}, {name} | ✅ |
| parking_slot | slot_id, (lot_id, slot_code) | both | ✅ |
| sensor | sensor_id, slot_id, serial_no | all three | ✅ |
| tariff | tariff_id, (lot_id, type_id) | both | ✅ |
| reservation | reservation_id | {reservation_id} | ✅ |
| parking_session | session_id, reservation_id* | {session_id}, {reservation_id}* | ✅ |
| payment | payment_id, session_id | both | ✅ |
| sensor_event, slot_status_log | event_id / log_id | single key | ✅ |

\* `reservation_id` is UNIQUE but nullable, so it's an alternate key only for sessions that came from a reservation.

Every determinant is a candidate key, so **the schema is in BCNF**.

### Design notes the examiner may ask about

- **`reservation.user_id` vs `vehicle.owner_id`:** the reservation stores `user_id` even though it could be derived through the vehicle. We keep it on purpose, because a booking records *who booked*, and that's history that stays true if the vehicle later changes owner. A trigger (`trg_reservation_validate`) makes sure the booker owns the vehicle at booking time.
- **`parking_slot.status`:** this is derivable from the open sessions and sensor readings. We store it as a *controlled denormalization* for fast availability lookups, and triggers keep it consistent (`trg_session_entry`, `trg_session_exit`, `trg_sensor_event`). Every change is audited in `slot_status_log`.
- **`payment.amount`:** derivable from the tariff and duration, but we store it so that a later tariff change doesn't rewrite historical bills.
- **`mv_daily_revenue`:** a materialized view. It's a reporting cache, not a base table, so it doesn't affect normal form.
