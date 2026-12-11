-- Run everything in order:
--   psql -U postgres -f run_all.sql      (from inside the database folder)
\set ON_ERROR_STOP on
\i 00_create_database.sql
\c parkify
\i 01_module1_users_vehicles.sql
\i 02_module2_lots_slots_reservations.sql
\i 03_module3_billing_reports.sql
\i 04_seed_data.sql
\echo 'Parkify database created and seeded.'
