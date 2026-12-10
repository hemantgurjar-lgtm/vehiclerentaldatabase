-- ============================================================================
--  DriveNest — behavioral constraints & integrity triggers
--
--  Runs AFTER schema.sql. Adds:
--   1. A reusable `updated_at` maintenance trigger applied to every mutable table.
--   2. The overlap-prevention trigger that stops two hold-status bookings on
--      the same vehicle from overlapping in time.
--
--  Rationale for a trigger (not an exclusion constraint):
--   CANCELLED bookings must free the vehicle again. An exclusion constraint
--   cannot ignore "cancelled" rows, but a trigger that only counts
--   confirmed/active bookings can.
-- ============================================================================

BEGIN;

-- ---------------------------------------------------------------------------
-- 1. updated_at maintenance
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

DO $$
DECLARE t TEXT;
BEGIN
    -- Only tables that actually have an updated_at column.
    FOREACH t IN ARRAY ARRAY[
        'users','customers','owners','admins',
        'addresses','vehicles','bookings','payments'
    ] LOOP
        EXECUTE format(
            'DROP TRIGGER IF EXISTS trg_%I_updated_at ON %I;',
            t, t);
        EXECUTE format(
            'CREATE TRIGGER trg_%I_updated_at
             BEFORE UPDATE ON %I
             FOR EACH ROW EXECUTE FUNCTION set_updated_at();',
            t, t);
    END LOOP;
END;
$$;

-- ---------------------------------------------------------------------------
-- 2. Booking overlap prevention
--    "Holding" statuses are the ones that actually occupy the vehicle:
--    confirmed + active. A new/updated booking in a holding status may not
--    overlap any other holding booking on the same vehicle.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION prevent_booking_overlap()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    is_holding BOOLEAN;
    clash    RECORD;
BEGIN
    is_holding := NEW.status IN ('confirmed', 'active');
    IF NOT is_holding THEN
        -- pending / completed / cancelled never hold the vehicle
        RETURN NEW;
    END IF;

    SELECT b.id
      INTO clash
      FROM   bookings b
     WHERE  b.vehicle_id = NEW.vehicle_id
       AND  b.id         <> NEW.id
       AND  b.status     IN ('confirmed','active')
       -- half-open range overlap test
       AND  b.starts_at  < NEW.ends_at
       AND  b.ends_at    > NEW.starts_at
     LIMIT 1;

    IF FOUND THEN
        RAISE EXCEPTION
            'Booking for vehicle % conflicts with existing booking % (overlapping dates)',
            NEW.vehicle_id, clash.id
            USING ERRCODE = '23505';   -- unique_violation, mappable to a friendly message
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_bookings_no_overlap
    BEFORE INSERT OR UPDATE OF vehicle_id, starts_at, ends_at, status
    ON bookings
    FOR EACH ROW
    EXECUTE FUNCTION prevent_booking_overlap();

-- ---------------------------------------------------------------------------
-- 3. Small cross-field guards not obvious inline
-- ---------------------------------------------------------------------------
-- A refund may only be created for a payment that was actually captured/failed-refundable.
CREATE OR REPLACE FUNCTION refund_requires_paid_payment()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE paid NUMERIC;
BEGIN
    SELECT amount INTO paid
      FROM payments p
     WHERE p.id = NEW.payment_id
       AND p.status IN ('captured','authorized','refunded');
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Refund % references payment % which is not in a refundable state',
            NEW.id, NEW.payment_id
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_refunds_paid_payment
    BEFORE INSERT ON refunds
    FOR EACH ROW
    EXECUTE FUNCTION refund_requires_paid_payment();

-- A refund may never exceed what was paid, and the retained charge may not
-- push (refund + charge) above the payment amount.
CREATE OR REPLACE FUNCTION refund_split_within_payment()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE pay_amount NUMERIC;
BEGIN
    SELECT p.amount INTO pay_amount FROM payments p WHERE p.id = NEW.payment_id;
    IF NEW.amount + NEW.cancellation_charge > pay_amount THEN
        RAISE EXCEPTION
            'Refund % + charge % exceeds payment amount %',
            NEW.amount, NEW.cancellation_charge, pay_amount
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_refunds_split_within_payment
    BEFORE INSERT OR UPDATE OF amount, cancellation_charge ON refunds
    FOR EACH ROW
    EXECUTE FUNCTION refund_split_within_payment();

-- An extension may only push the booking's end later, never earlier.
CREATE OR REPLACE FUNCTION extension_extends_booking()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE old_end TIMESTAMPTZ;
BEGIN
    SELECT ends_at INTO old_end FROM bookings b WHERE b.id = NEW.booking_id;
    IF NEW.new_ends_at < old_end THEN
        RAISE EXCEPTION
            'Extension % sets new end % earlier than current booking end %',
            NEW.id, NEW.new_ends_at, old_end
            USING ERRCODE = 'check_violation';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_extensions_extends_booking
    BEFORE INSERT OR UPDATE OF new_ends_at ON booking_extensions
    FOR EACH ROW
    EXECUTE FUNCTION extension_extends_booking();

COMMIT;
