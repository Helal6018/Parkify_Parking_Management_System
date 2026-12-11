# Parkify – Smart Parking Management System

A DBMS course project built on **PostgreSQL 18**, with a small **Python Flask** web front end.

Drivers find and reserve parking slots, operators check vehicles in and out at the gate, IoT sensors update slot status, and the system bills each stay with hourly rates, daily caps and overstay surcharges. Most of the business logic lives in the database itself: constraints, triggers, functions, procedures and views.

## Quick start

```powershell
powershell -ExecutionPolicy Bypass -File setup.ps1
```

The script asks for your PostgreSQL password the first time, then:
1. creates and seeds the `parkify` database
2. runs the 20 database tests
3. installs the Python packages
4. starts the app at http://127.0.0.1:5000

Demo logins (password `parkify123`):

| Role | Email |
|---|---|
| Admin | admin@parkify.local |
| Operator (gate staff) | operator@parkify.local |
| Driver | ayesha@example.com, tanvir@example.com, … |

To reset the data at any time: `psql -U postgres -f database/run_all.sql` (run it from inside `database/`).

## Project structure

```
database/
  00_create_database.sql
  01_module1_users_vehicles.sql            <- Member 1
  02_module2_lots_slots_reservations.sql   <- Member 2
  03_module3_billing_reports.sql           <- Member 3
  04_seed_data.sql                         sample data
  05_sample_queries.sql                    15 demo queries, grouped by module
  06_tests.sql                             20 business-rule tests (rolled back)
  run_all.sql                              runs 00-04 in order
app/
  app.py, db.py, auth.py                   Flask app, DB helper, login guard
  routes/users.py                          <- Member 1
  routes/parking.py                        <- Member 2
  routes/billing.py                        <- Member 3
  templates/, static/style.css
  smoke_test.py                            end-to-end web test
docs/
  er_diagram.md                            ER diagram (Mermaid) + cardinalities
  normalization.md                         FDs, 1NF -> BCNF
  survey_google_form.md                    user survey questions
```

## Team split (by module)

| | Member 1 – Users & Vehicles | Member 2 – Lots, Slots & Reservations | Member 3 – Billing & Reports |
|---|---|---|---|
| **Tables** | app_user, vehicle_type, vehicle | parking_lot, parking_slot, sensor, sensor_event, reservation, parking_session | tariff, payment, slot_status_log |
| **DB logic** | email/phone domains, plate CHECK, `register_user()`, `check_login()` (salted SHA-256) | `EXCLUDE` no-double-booking, partial unique indexes, `find_available_slots()`, `check_in` procedure, reservation/session/sensor triggers, `mark_no_shows()` | `calculate_fee()`, exit/audit/payment triggers, `check_out` & `pay_bill` procedures, 4 views + 1 materialized view |
| **Web pages** | login, register, my vehicles, history, users | lots, slot map, reserve, reservations, gate check-in, sensor simulation | check-out, payments, reports |
| **Queries** | Q1–Q4 | Q5–Q9 | Q10–Q15 |
| **Docs** | ER diagram | normalization | report & slides compilation |

Each member should be ready to explain their own module's tables, constraints, triggers and queries in the viva.

## DBMS concepts covered

- **DDL:** PK, FK (CASCADE / RESTRICT / SET NULL), UNIQUE, composite UNIQUE, CHECK, DEFAULT, custom DOMAINs
- **Advanced constraints:** `EXCLUDE USING gist` on time ranges, partial unique indexes
- **12 tables** across 3 modules
- **PL/pgSQL:** 8 functions, 3 stored procedures, 7 triggers (BEFORE/AFTER, INSERT/UPDATE)
- **Views:** 4 views + 1 materialized view (refreshed concurrently)
- **Queries:** joins, LEFT JOIN, GROUP BY/HAVING, subqueries, CTEs, NOT EXISTS, window functions (RANK, moving average), DISTINCT ON, FILTER, ROLLUP
- **Transactions:** procedures run atomically; the web app rolls back on any DB error
- **Security:** salted, iterated SHA-256 password hashing in core PostgreSQL (no extension; pgcrypto’s DLL is blocked by Windows Smart App Control), role-based page access
- **Normalization:** the schema is in BCNF (see `docs/normalization.md`)

## Business rules enforced by the database

| Rule | How |
|---|---|
| No double booking of a slot | `EXCLUDE` constraint on `tstzrange(start, end)` |
| A vehicle can only be parked in one place | partial unique index on active sessions |
| A slot holds one vehicle | partial unique index + `session_validate` trigger |
| Vehicle must fit the slot (bike < car < SUV) | `vehicle_fits_slot()` in triggers |
| You can only book with your own vehicle | `reservation_validate` trigger |
| Fee = ceil(hours) × rate, capped per day, + overstay surcharge | `calculate_fee()` |
| Slot status follows check-in/out and sensors | triggers, audited in `slot_status_log` |
