-- =====================================================================
-- Parkify - Smart Parking Management System
-- MODULE 1 : Users & Vehicles                     (Owner: Member 1)
-- ---------------------------------------------------------------------
-- Tables : app_user, vehicle_type, vehicle
-- Concepts shown : PK/FK, UNIQUE, CHECK, DEFAULT, domains, regex check,
--                  ON DELETE CASCADE / RESTRICT, indexes
-- =====================================================================

-- No extensions are used: the project runs on core PostgreSQL only
-- Password hashing uses only core PostgreSQL (sha256, gen_random_uuid), so it needs no
-- extension DLL. pgcrypto was dropped: Windows Smart App Control blocks its unsigned DLL.

-- Reusable domains -----------------------------------------------------
CREATE DOMAIN email_t AS VARCHAR(120)
    CHECK (VALUE ~* '^[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}$');

CREATE DOMAIN phone_t AS VARCHAR(20)
    CHECK (VALUE ~ '^\+?[0-9 -]{7,20}$');

-- ---------------------------------------------------------------------
-- app_user : every person using the system (drivers, operators, admins)
-- ---------------------------------------------------------------------
CREATE TABLE app_user (
    user_id        SERIAL        PRIMARY KEY,
    full_name      VARCHAR(100)  NOT NULL,
    email          email_t       NOT NULL UNIQUE,
    phone          phone_t,
    password_hash  TEXT          NOT NULL,
    role           VARCHAR(10)   NOT NULL DEFAULT 'driver'
                   CHECK (role IN ('driver', 'operator', 'admin')),
    is_active      BOOLEAN       NOT NULL DEFAULT TRUE,
    created_at     TIMESTAMPTZ   NOT NULL DEFAULT now()
);

-- ---------------------------------------------------------------------
-- vehicle_type : lookup table. size_rank lets a smaller vehicle use a
-- larger slot (e.g. a Car may park in an SUV slot, never the reverse).
-- ---------------------------------------------------------------------
CREATE TABLE vehicle_type (
    type_id     SMALLSERIAL  PRIMARY KEY,
    type_name   VARCHAR(30)  NOT NULL UNIQUE,
    size_rank   SMALLINT     NOT NULL UNIQUE CHECK (size_rank BETWEEN 1 AND 10)
);

-- ---------------------------------------------------------------------
-- vehicle : a vehicle registered by a user
-- ---------------------------------------------------------------------
CREATE TABLE vehicle (
    vehicle_id   SERIAL       PRIMARY KEY,
    owner_id     INT          NOT NULL REFERENCES app_user(user_id) ON DELETE CASCADE,
    type_id      SMALLINT     NOT NULL REFERENCES vehicle_type(type_id) ON DELETE RESTRICT,
    plate_no     VARCHAR(15)  NOT NULL UNIQUE
                 CHECK (plate_no = upper(plate_no) AND plate_no ~ '^[A-Z0-9-]{4,15}$'),
    make         VARCHAR(30),
    model        VARCHAR(30),
    color        VARCHAR(20),
    is_electric  BOOLEAN      NOT NULL DEFAULT FALSE,
    registered_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_vehicle_owner ON vehicle(owner_id);

-- Helper: hash a password -------------------------------------------
-- Salted, iterated SHA-256 (key stretching), stored as
--   sha256$<iterations>$<salt>$<hex digest>
-- A random salt per user means equal passwords get different hashes;
-- the iterations make brute-force guessing slow.
CREATE OR REPLACE FUNCTION hash_password(
    p_password TEXT, p_salt TEXT DEFAULT NULL, p_iter INT DEFAULT 5000)
RETURNS TEXT
LANGUAGE plpgsql VOLATILE AS $$
DECLARE
    v_salt TEXT  := COALESCE(p_salt, replace(gen_random_uuid()::text, '-', ''));
    v_pw   BYTEA := convert_to(p_password, 'UTF8');
    v_h    BYTEA;
BEGIN
    v_h := sha256(convert_to(v_salt, 'UTF8') || v_pw);
    FOR i IN 2..p_iter LOOP
        v_h := sha256(v_h || v_pw);
    END LOOP;
    RETURN 'sha256$' || p_iter || '$' || v_salt || '$' || encode(v_h, 'hex');
END;
$$;

-- Helper: does a password match a stored hash? ------------------------
CREATE OR REPLACE FUNCTION verify_password(p_password TEXT, p_hash TEXT)
RETURNS BOOLEAN
LANGUAGE sql STABLE AS $$
    SELECT split_part(p_hash, '$', 1) = 'sha256'
       AND hash_password(p_password,
                         split_part(p_hash, '$', 3),
                         split_part(p_hash, '$', 2)::int) = p_hash;
$$;

-- Helper: create a user with a hashed password ------------------------
CREATE OR REPLACE FUNCTION register_user(
    p_name TEXT, p_email TEXT, p_phone TEXT, p_password TEXT, p_role TEXT DEFAULT 'driver')
RETURNS INT
LANGUAGE plpgsql AS $$
DECLARE
    v_id INT;
BEGIN
    INSERT INTO app_user(full_name, email, phone, password_hash, role)
    VALUES (p_name, lower(p_email), p_phone, hash_password(p_password), p_role)
    RETURNING user_id INTO v_id;
    RETURN v_id;
END;
$$;

-- Helper: verify login, returns user_id or NULL -----------------------
CREATE OR REPLACE FUNCTION check_login(p_email TEXT, p_password TEXT)
RETURNS INT
LANGUAGE sql STABLE AS $$
    SELECT user_id
    FROM app_user
    WHERE email = lower(p_email)
      AND is_active
      AND verify_password(p_password, password_hash);
$$;
