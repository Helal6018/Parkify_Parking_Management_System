# Parkify – ER Diagram

Preview with any Mermaid viewer: the VS Code "Markdown Preview Mermaid Support" extension, GitHub, or https://mermaid.live. Export it as PNG/SVG for the report.

```mermaid
erDiagram
    APP_USER ||--o{ VEHICLE : owns
    VEHICLE_TYPE ||--o{ VEHICLE : classifies
    VEHICLE_TYPE ||--o{ PARKING_SLOT : "slot size"
    APP_USER |o--o{ PARKING_LOT : manages
    PARKING_LOT ||--|{ PARKING_SLOT : contains
    PARKING_SLOT ||--|| SENSOR : "monitored by"
    SENSOR ||--o{ SENSOR_EVENT : reports
    APP_USER ||--o{ RESERVATION : makes
    VEHICLE ||--o{ RESERVATION : "booked for"
    PARKING_SLOT ||--o{ RESERVATION : "reserved in"
    VEHICLE ||--o{ PARKING_SESSION : parks
    PARKING_SLOT ||--o{ PARKING_SESSION : hosts
    RESERVATION |o--o| PARKING_SESSION : "fulfilled by"
    PARKING_SESSION ||--o| PAYMENT : "billed as"
    PARKING_LOT ||--o{ TARIFF : prices
    VEHICLE_TYPE ||--o{ TARIFF : "rate for"
    PARKING_SLOT ||--o{ SLOT_STATUS_LOG : "audited in"

    APP_USER {
        int user_id PK
        varchar full_name
        email_t email UK
        phone_t phone
        text password_hash
        varchar role "driver|operator|admin"
        boolean is_active
        timestamptz created_at
    }
    VEHICLE_TYPE {
        smallint type_id PK
        varchar type_name UK
        smallint size_rank UK
    }
    VEHICLE {
        int vehicle_id PK
        int owner_id FK
        smallint type_id FK
        varchar plate_no UK
        varchar make
        varchar model
        varchar color
        boolean is_electric
    }
    PARKING_LOT {
        int lot_id PK
        varchar name UK
        varchar address
        varchar city
        numeric latitude
        numeric longitude
        smallint total_floors
        time open_time
        time close_time
        int manager_id FK
    }
    PARKING_SLOT {
        int slot_id PK
        int lot_id FK
        varchar slot_code "UK with lot_id"
        smallint floor_no
        smallint type_id FK
        boolean has_ev_charger
        varchar status "available|occupied|maintenance"
    }
    SENSOR {
        int sensor_id PK
        int slot_id FK,UK
        varchar serial_no UK
        date installed_on
        timestamptz last_heartbeat
    }
    SENSOR_EVENT {
        bigint event_id PK
        int sensor_id FK
        timestamptz event_time
        boolean is_occupied
    }
    RESERVATION {
        int reservation_id PK
        int user_id FK
        int vehicle_id FK
        int slot_id FK
        timestamptz start_time
        timestamptz end_time
        varchar status
    }
    PARKING_SESSION {
        int session_id PK
        int vehicle_id FK
        int slot_id FK
        int reservation_id FK,UK
        timestamptz entry_time
        timestamptz exit_time
    }
    TARIFF {
        int tariff_id PK
        int lot_id FK
        smallint type_id FK
        numeric rate_per_hour
        numeric daily_max
        numeric overstay_pct
    }
    PAYMENT {
        int payment_id PK
        int session_id FK,UK
        numeric amount
        varchar method
        varchar status "pending|paid|refunded"
        timestamptz paid_at
    }
    SLOT_STATUS_LOG {
        bigint log_id PK
        int slot_id FK
        varchar old_status
        varchar new_status
        timestamptz changed_at
    }
```

## Relationship summary

| Relationship | Cardinality | Enforced by |
|---|---|---|
| User owns Vehicle | 1 : N | `vehicle.owner_id` FK, ON DELETE CASCADE |
| Lot contains Slot | 1 : N (total) | `parking_slot.lot_id` FK, UNIQUE(lot_id, slot_code) |
| Slot has Sensor | 1 : 1 | `sensor.slot_id` UNIQUE FK |
| Reservation fulfilled by Session | 1 : 0..1 | `parking_session.reservation_id` UNIQUE FK |
| Session billed as Payment | 1 : 0..1 | `payment.session_id` UNIQUE FK |
| Lot × Vehicle type → Tariff | M : N, resolved by `tariff` | UNIQUE(lot_id, type_id) |
| Slot ↔ Reservation (time) | no overlapping confirmed bookings | `EXCLUDE USING gist` |
| Vehicle / Slot ↔ active Session | at most one at a time | partial unique indexes `WHERE exit_time IS NULL` |
