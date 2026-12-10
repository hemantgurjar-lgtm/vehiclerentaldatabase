-- ============================================================================
--  DriveNest — Vehicle Rental Platform
--  PostgreSQL schema (module: vehicle-rental-database)
--
--  Target : PostgreSQL 13+   (uses the built-in gen_random_uuid())
--  Charset: UTF-8
--
--  Conventions (all documented in docs/database-design.md):
--   * Primary keys : UUID, default gen_random_uuid()
--   * Money        : NUMERIC(12,2), currency CHAR(3) default 'INR'
--   * Status       : VARCHAR + CHECK IN(...)   (deliberately NOT PG ENUM)
--   * Timestamps   : TIMESTAMPTZ for absolute time, DATE for calendar dates
--   * created_at / updated_at on every mutable table
--   * FKs: ON DELETE per the relationship's real semantics
--
--  Run order:  schema.sql  ->  constraints.sql  ->  indexes.sql  ->  views.sql
--              seed/sample-data.sql runs AFTER the schema is in place.
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- Extensions
-- gen_random_uuid() is built into PostgreSQL 13+. On 10-12 you would instead
-- run:  CREATE EXTENSION IF NOT EXISTS pgcrypto;
-- ---------------------------------------------------------------------------
CREATE EXTENSION IF NOT EXISTS "plpgsql";

-- ============================================================================
-- MODULE A — USERS, ROLES & PERMISSIONS
-- ============================================================================

-- The single source of truth for every account. Role-specific details live in
-- the 1:1 satellite tables below so a customer who is also an owner can hold
-- both without duplicated columns. Sanctum-compatible.
CREATE TABLE users (
    id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name                VARCHAR(120)  NOT NULL,
    email               VARCHAR(190)  NOT NULL,
    phone               VARCHAR(24)   NULL,
    password            VARCHAR(255)  NULL,            -- nullable to allow SSO/OAuth
    email_verified_at   TIMESTAMPTZ   NULL,
    remember_token      VARCHAR(100)  NULL,            -- Laravel session auth
    avatar_path         VARCHAR(512)  NULL,
    status              VARCHAR(20)   NOT NULL DEFAULT 'active',
    created_at          TIMESTAMPTZ   NOT NULL DEFAULT now(),
    updated_at          TIMESTAMPTZ   NOT NULL DEFAULT now(),

    CONSTRAINT users_email_unique UNIQUE (email),
    CONSTRAINT users_phone_unique UNIQUE (phone),
    CONSTRAINT users_status_chk   CHECK (status IN ('active','suspended','deleted')),
    CONSTRAINT users_email_fmt    CHECK (email ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$')
);

-- RBAC: many-to-many between users and roles, plus a permissions matrix.
CREATE TABLE roles (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name        VARCHAR(50)  NOT NULL,                -- display name
    slug        VARCHAR(50)  NOT NULL,                 -- 'customer','owner','admin'
    description VARCHAR(255) NULL,
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),

    CONSTRAINT roles_slug_unique UNIQUE (slug),
    CONSTRAINT roles_name_chk    CHECK (name <> '')
);

CREATE TABLE permissions (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name        VARCHAR(100) NOT NULL,
    slug        VARCHAR(100) NOT NULL,                 -- 'bookings.create','vehicles.approve'
    description VARCHAR(255) NULL,

    CONSTRAINT permissions_slug_unique UNIQUE (slug)
);

CREATE TABLE role_permissions (
    role_id       UUID NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
    permission_id UUID NOT NULL REFERENCES permissions(id) ON DELETE CASCADE,
    PRIMARY KEY (role_id, permission_id)
);

CREATE TABLE user_roles (
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    role_id UUID NOT NULL REFERENCES roles(id) ON DELETE CASCADE,
    assigned_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, role_id)
);

-- ---- 1:1 role profiles ----------------------------------------------------

CREATE TABLE customers (
    user_id         UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    license_number  VARCHAR(40)  NULL,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),

    CONSTRAINT customers_license_chk CHECK (license_number IS NULL OR length(license_number) >= 6)
);

CREATE TABLE owners (
    user_id       UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    business_name VARCHAR(120)  NOT NULL,
    about         TEXT          NULL,
    is_verified   BOOLEAN       NOT NULL DEFAULT false,
    created_at    TIMESTAMPTZ   NOT NULL DEFAULT now(),
    updated_at    TIMESTAMPTZ   NOT NULL DEFAULT now()
);

CREATE TABLE admins (
    user_id     UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    title       VARCHAR(120) NULL,
    is_super    BOOLEAN NOT NULL DEFAULT false,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Laravel Sanctum's personal access tokens (kept here so the backend needs no
-- auth migration). Card/CVV is NEVER stored anywhere in this platform.
CREATE TABLE personal_access_tokens (
    id            BIGINT GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
    tokenable_type VARCHAR(80) NOT NULL,
    tokenable_id   UUID        NOT NULL,               -- points at users.id
    name          VARCHAR(255) NOT NULL,
    token         VARCHAR(64)  NOT NULL,
    abilities     JSONB        NOT NULL DEFAULT '[]',
    last_used_at  TIMESTAMPTZ  NULL,
    expires_at    TIMESTAMPTZ  NULL,
    created_at    TIMESTAMPTZ  NULL,
    updated_at    TIMESTAMPTZ  NULL,
    CONSTRAINT personal_tokens_token_unique UNIQUE (token)
);

-- ============================================================================
-- MODULE C — LOCATIONS  (referenced before vehicles/bookings need it)
-- ============================================================================

-- Coarse geographic region (a city). Vehicles, user home, and cities all
-- point here.
CREATE TABLE locations (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name       VARCHAR(120) NOT NULL,
    country    CHAR(3)      NOT NULL DEFAULT 'IN',
    latitude   DOUBLE PRECISION NULL,
    longitude  DOUBLE PRECISION NULL,
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now(),

    CONSTRAINT locations_name_country_unique UNIQUE (name, country),
    CONSTRAINT locations_lat_chk  CHECK (latitude  BETWEEN -90  AND 90),
    CONSTRAINT locations_lng_chk  CHECK (longitude BETWEEN -180 AND 180)
);

-- Fine-grained physical point (a delivery/pickup address) that belongs to a
-- city and can carry its own GPS coordinate.
CREATE TABLE addresses (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    location_id UUID NOT NULL REFERENCES locations(id) ON DELETE CASCADE,
    label       VARCHAR(160) NULL,                 -- "Gates", "Home", "Station"
    line1       VARCHAR(160) NOT NULL,
    line2       VARCHAR(160) NULL,
    pincode     CHAR(6)      NULL,
    latitude    DOUBLE PRECISION NULL,
    longitude   DOUBLE PRECISION NULL,
    created_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ  NOT NULL DEFAULT now(),

    CONSTRAINT addresses_pincode_chk CHECK (pincode IS NULL OR pincode ~ '^[0-9]{6}$'),
    CONSTRAINT addresses_lat_chk  CHECK (latitude  BETWEEN -90  AND 90),
    CONSTRAINT addresses_lng_chk  CHECK (longitude BETWEEN -180 AND 180)
);

-- ============================================================================
-- MODULE B — VEHICLES (normalized: categories, brands, models, body types)
-- ============================================================================

CREATE TABLE vehicle_categories (
    id   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(30) NOT NULL,                      -- 'car' / 'bike'
    slug VARCHAR(30) NOT NULL,
    CONSTRAINT vehicle_categories_slug_unique UNIQUE (slug),
    CONSTRAINT vehicle_categories_name_chk CHECK (name IN ('car','bike'))
);

CREATE TABLE vehicle_brands (
    id   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    name VARCHAR(80) NOT NULL,                      -- 'BMW','Toyota',...
    slug VARCHAR(80) NOT NULL,
    CONSTRAINT vehicle_brands_slug_unique UNIQUE (slug)
);

-- A model belongs to exactly one brand and one category (a Model 3 is a car).
CREATE TABLE vehicle_models (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    brand_id    UUID NOT NULL REFERENCES vehicle_brands(id) ON DELETE RESTRICT,
    category_id UUID NOT NULL REFERENCES vehicle_categories(id) ON DELETE RESTRICT,
    name        VARCHAR(80) NOT NULL,                -- '3 Series','Fortuner'
    slug        VARCHAR(100) NOT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vehicle_models_slug_unique UNIQUE (slug),
    CONSTRAINT vehicle_models_brand_category_unique UNIQUE (brand_id, category_id, name)
);

-- Body / trim type (SUV, Sedan, Naked bike, Scooter...). Belongs to a category.
CREATE TABLE vehicle_body_types (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    category_id UUID NOT NULL REFERENCES vehicle_categories(id) ON DELETE CASCADE,
    name        VARCHAR(40) NOT NULL,
    slug        VARCHAR(40) NOT NULL,
    CONSTRAINT vehicle_body_types_slug_unique UNIQUE (slug),
    CONSTRAINT vehicle_body_types_cat_name_unique UNIQUE (category_id, name)
);

-- The listable, rentable vehicle. Core specs that are filtered/sorted on
-- (price, seats, fuel, transmission, mileage) stay as columns; the flexible
-- feature tag-list is JSONB. Rating is NOT stored — it is derived (see views).
CREATE TABLE vehicles (
    id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_id           UUID NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    model_id           UUID NOT NULL REFERENCES vehicle_models(id) ON DELETE RESTRICT,
    body_type_id       UUID NULL REFERENCES vehicle_body_types(id) ON DELETE SET NULL,
    location_id        UUID NULL REFERENCES locations(id) ON DELETE SET NULL,

    title              VARCHAR(120) NOT NULL,        -- display name
    description        TEXT NULL,
    base_price_per_day NUMERIC(12,2) NOT NULL,       -- in `currency`
    currency           CHAR(3) NOT NULL DEFAULT 'INR',
    mileage            VARCHAR(20) NULL,             -- "8.2 km/l" or "4.8 km/kWh"
    fuel               VARCHAR(20) NOT NULL,
    transmission       VARCHAR(12) NOT NULL,
    seats              SMALLINT  NOT NULL,
    features           JSONB NOT NULL DEFAULT '[]',  -- ["Bluetooth","Sunroof",...]

    operational_status VARCHAR(20) NOT NULL DEFAULT 'available',
    approval_status    VARCHAR(20) NOT NULL DEFAULT 'pending',
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at         TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vehicles_price_positive CHECK (base_price_per_day > 0),
    CONSTRAINT vehicles_seats_chk      CHECK (seats BETWEEN 1 AND 10),
    CONSTRAINT vehicles_fuel_chk CHECK (fuel IN
        ('Petrol','Diesel','Electric','Hybrid','CNG','LPG')),
    CONSTRAINT vehicles_trans_chk CHECK (transmission IN ('Automatic','Manual')),
    CONSTRAINT vehicles_op_status_chk CHECK (operational_status IN
        ('available','rented','maintenance')),
    CONSTRAINT vehicles_approval_chk CHECK (approval_status IN
        ('pending','approved','rejected')),
    CONSTRAINT vehicles_approval_fk_chk
        CHECK (approval_status <> 'rejected' OR operational_status = 'maintenance')
);

CREATE TABLE vehicle_images (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vehicle_id   UUID NOT NULL REFERENCES vehicles(id) ON DELETE CASCADE,
    path         VARCHAR(512) NOT NULL,              -- storage path / URL
    sort_order   SMALLINT NOT NULL DEFAULT 0,
    is_primary   BOOLEAN  NOT NULL DEFAULT false,
    created_at   TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vehicle_images_path_chk CHECK (path <> '')
);

-- ============================================================================
-- MODULE G — DOCUMENTS & VERIFICATION
-- (file binaries stay in object storage; the DB keeps a secure reference)
-- ============================================================================

CREATE TABLE vehicle_documents (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vehicle_id  UUID NOT NULL REFERENCES vehicles(id) ON DELETE CASCADE,
    doc_type    VARCHAR(30) NOT NULL,                -- RC/Insurance/Fitness/Owner ID
    file_ref    VARCHAR(512) NOT NULL,               -- storage reference, never the file
    status      VARCHAR(15) NOT NULL DEFAULT 'pending',
    submitted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at  DATE NULL,
    verified_by UUID NULL REFERENCES users(id) ON DELETE SET NULL,  -- an admin
    verified_at TIMESTAMPTZ NULL,

    CONSTRAINT vehicle_documents_type_chk CHECK (doc_type IN
        ('RC','Insurance','Fitness Certificate','Owner ID Proof')),
    CONSTRAINT vehicle_documents_status_chk CHECK (status IN
        ('pending','verified','rejected','expired'))
);

CREATE TABLE customer_documents (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id     UUID NOT NULL REFERENCES customers(user_id) ON DELETE CASCADE,
    doc_type    VARCHAR(30) NOT NULL,                -- Driving License / ID / Address
    file_ref    VARCHAR(512) NOT NULL,
    status      VARCHAR(15) NOT NULL DEFAULT 'pending',
    submitted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at  DATE NULL,
    verified_by UUID NULL REFERENCES users(id) ON DELETE SET NULL,
    verified_at TIMESTAMPTZ NULL,

    CONSTRAINT customer_documents_type_chk CHECK (doc_type IN
        ('Driving License','Government ID','Address Proof')),
    CONSTRAINT customer_documents_status_chk CHECK (status IN
        ('pending','verified','rejected','expired'))
);

-- ============================================================================
-- MODULE D — AVAILABILITY  (explicit blocks, e.g. maintenance / owner off-date)
-- The availability *calendar* is: active/confirmed bookings UNION these blocks.
-- ============================================================================

CREATE TABLE blocked_dates (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vehicle_id UUID NOT NULL REFERENCES vehicles(id) ON DELETE CASCADE,
    from_date  DATE NOT NULL,
    to_date    DATE NOT NULL,
    reason     VARCHAR(120) NULL,                    -- 'Service','Owner travel',...
    created_by UUID NULL REFERENCES users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT blocked_dates_range_chk CHECK (to_date >= from_date),
    CONSTRAINT blocked_dates_reason_chk CHECK (reason IS NULL OR reason <> '')
);

-- ============================================================================
-- MODULE E + F — BOOKINGS, EXTENSIONS, PAYMENTS, REFUNDS
-- ============================================================================

CREATE TABLE bookings (
    id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vehicle_id         UUID NOT NULL REFERENCES vehicles(id) ON DELETE RESTRICT,
    customer_id        UUID NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    pickup_address_id  UUID NULL REFERENCES addresses(id) ON DELETE SET NULL,
    drop_address_id    UUID NULL REFERENCES addresses(id) ON DELETE SET NULL,

    -- one timestamptz each = date+time combined (keeps the overlap range clean)
    starts_at          TIMESTAMPTZ NOT NULL,
    ends_at            TIMESTAMPTZ NOT NULL,
    rental_days        INTEGER NOT NULL,

    -- price snapshot at booking time (the exact charges the customer agreed to)
    base_amount        NUMERIC(12,2) NOT NULL,
    tax_amount         NUMERIC(12,2) NOT NULL DEFAULT 0,
    delivery_amount    NUMERIC(12,2) NOT NULL DEFAULT 0,
    total_amount       NUMERIC(12,2) NOT NULL,
    currency           CHAR(3) NOT NULL DEFAULT 'INR',

    status             VARCHAR(15) NOT NULL DEFAULT 'pending',
    cancelled_at       TIMESTAMPTZ NULL,
    cancellation_reason VARCHAR(60) NULL,
    refund_amount      NUMERIC(12,2) NULL,            -- 0..total, set on refund
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at         TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT bookings_starts_before_ends CHECK (ends_at > starts_at),
    CONSTRAINT bookings_days_positive      CHECK (rental_days > 0),
    CONSTRAINT bookings_total_matches      CHECK (total_amount = base_amount + tax_amount + delivery_amount),
    CONSTRAINT bookings_status_chk CHECK (status IN
        ('pending','confirmed','active','completed','cancelled')),
    CONSTRAINT bookings_cancellation_chk CHECK (
        status <> 'cancelled'
        OR (cancelled_at IS NOT NULL AND cancellation_reason IS NOT NULL)
    ),
    CONSTRAINT bookings_refund_nonneg CHECK (refund_amount IS NULL OR refund_amount >= 0)
);

-- Lifecycle audit (doubles as part of "Admin Activity"): every status change.
CREATE TABLE booking_status_log (
    id           UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    booking_id   UUID NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
    from_status  VARCHAR(15) NULL,
    to_status    VARCHAR(15) NOT NULL,
    note         TEXT NULL,
    changed_by   UUID NULL REFERENCES users(id) ON DELETE SET NULL,
    at           TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT booking_status_log_to_chk CHECK (to_status IN
        ('pending','confirmed','active','completed','cancelled'))
);

-- Rental extensions (a customer extends an active/confirmed booking).
CREATE TABLE booking_extensions (
    id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    booking_id    UUID NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
    new_ends_at   TIMESTAMPTZ NOT NULL,
    extra_days    INTEGER NOT NULL,
    extra_amount  NUMERIC(12,2) NOT NULL,
    status        VARCHAR(15) NOT NULL DEFAULT 'pending',
    requested_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    processed_at  TIMESTAMPTZ NULL,
    processed_by  UUID NULL REFERENCES users(id) ON DELETE SET NULL,

    CONSTRAINT booking_extensions_days_chk CHECK (extra_days > 0),
    CONSTRAINT booking_extensions_status_chk CHECK (status IN
        ('pending','approved','rejected'))
);

-- A booking can have several payment attempts; each captures the gateway result.
CREATE TABLE payments (
    id                   UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    booking_id           UUID NOT NULL REFERENCES bookings(id) ON DELETE RESTRICT,
    amount               NUMERIC(12,2) NOT NULL,
    currency             CHAR(3) NOT NULL DEFAULT 'INR',
    method               VARCHAR(30) NOT NULL,       -- 'Razorpay','UPI','Card'
    status               VARCHAR(15) NOT NULL DEFAULT 'pending',
    razorpay_payment_id  VARCHAR(64) NULL,            -- gateway reference only
    razorpay_order_id    VARCHAR(64) NULL,
    paid_at              TIMESTAMPTZ NULL,
    created_at           TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at           TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT payments_rzp_payment_unique UNIQUE (razorpay_payment_id),
    CONSTRAINT payments_rzp_order_unique    UNIQUE (razorpay_order_id),
    CONSTRAINT payments_amount_positive     CHECK (amount > 0),
    CONSTRAINT payments_status_chk CHECK (status IN
        ('pending','authorized','captured','failed','refunded'))
);

-- Immutable per-event ledger of what the gateway reported.
CREATE TABLE payment_transactions (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id     UUID NOT NULL REFERENCES payments(id) ON DELETE CASCADE,
    txn_ref        VARCHAR(64) NOT NULL,             -- gateway event id
    txn_type       VARCHAR(15) NOT NULL,             -- 'charge','refund'
    amount         NUMERIC(12,2) NOT NULL,
    currency       CHAR(3) NOT NULL DEFAULT 'INR',
    status         VARCHAR(15) NOT NULL,
    gateway_payload JSONB NULL,                     -- raw gateway event (no PII)
    at             TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT payment_transactions_ref_unique UNIQUE (txn_ref),
    CONSTRAINT payment_transactions_type_chk CHECK (txn_type IN ('charge','refund')),
    CONSTRAINT payment_transactions_status_chk CHECK (status IN
        ('initiated','authorized','captured','failed','refunded'))
);

-- Cancellation economics: how much to refund and how much to keep.
CREATE TABLE refunds (
    id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    payment_id         UUID NOT NULL REFERENCES payments(id) ON DELETE RESTRICT,
    booking_id         UUID NOT NULL REFERENCES bookings(id) ON DELETE RESTRICT,
    amount             NUMERIC(12,2) NOT NULL,       -- money returned to customer
    cancellation_charge NUMERIC(12,2) NOT NULL DEFAULT 0, -- money retained
    currency           CHAR(3) NOT NULL DEFAULT 'INR',
    reason             VARCHAR(160) NOT NULL,
    status             VARCHAR(15) NOT NULL DEFAULT 'pending',
    processed_at       TIMESTAMPTZ NULL,

    CONSTRAINT refunds_amount_nonneg CHECK (amount >= 0),
    CONSTRAINT refunds_charge_nonneg CHECK (cancellation_charge >= 0),
    CONSTRAINT refunds_status_chk CHECK (status IN
        ('pending','processed','failed','rejected'))
);

-- ============================================================================
-- MODULE H — REVIEWS & RATINGS  (ratings are derived, see views.sql)
-- ============================================================================

CREATE TABLE vehicle_reviews (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    vehicle_id UUID NOT NULL REFERENCES vehicles(id) ON DELETE CASCADE,
    customer_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    booking_id UUID NULL REFERENCES bookings(id) ON DELETE SET NULL,
    rating     SMALLINT NOT NULL,
    title      VARCHAR(120) NULL,
    body       TEXT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT vehicle_reviews_rating_chk CHECK (rating BETWEEN 1 AND 5),
    CONSTRAINT vehicle_reviews_one_per_booking UNIQUE (booking_id, customer_id),
    CONSTRAINT vehicle_reviews_body_chk CHECK (body IS NULL OR body <> '')
);

CREATE TABLE owner_reviews (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_id    UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    customer_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    rating      SMALLINT NOT NULL,
    body        TEXT NULL,
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT owner_reviews_rating_chk CHECK (rating BETWEEN 1 AND 5)
);

-- ============================================================================
-- MODULE I — ADMIN ACTIVITY / AUDIT
-- ============================================================================

CREATE TABLE admin_activities (
    id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    admin_id    UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    action      VARCHAR(60) NOT NULL,                -- 'vehicle.approve','user.suspend',...
    target_type VARCHAR(40) NULL,                     -- 'vehicle','user','booking',...
    target_id   UUID NULL,
    metadata    JSONB NULL,
    at          TIMESTAMPTZ NOT NULL DEFAULT now(),

    CONSTRAINT admin_activities_action_chk CHECK (action <> '')
);

COMMIT;
