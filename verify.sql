-- ============================================================================
--  DriveNest — verification & sanity checks
--
--  Run AFTER schema + constraints + indexes + views + seed are loaded.
--  Every "guard proof" is a PL/pgSQL DO block that EXPECTS an error and
--  confirms it happened, so this script never aborts the session.
--
--  On PostgreSQL 13+ this runs cleanly. Set:
--      \set ON_ERROR_STOP on
-- ============================================================================

\set ON_ERROR_STOP on

-- ---------------------------------------------------------------------------
-- 0. Row counts (the seed should have produced these)
-- ---------------------------------------------------------------------------
SELECT 'users'                       AS table_name, count(*) AS rows FROM users
UNION ALL SELECT 'customers',        count(*) FROM customers
UNION ALL SELECT 'owners',           count(*) FROM owners
UNION ALL SELECT 'admins',           count(*) FROM admins
UNION ALL SELECT 'locations',        count(*) FROM locations
UNION ALL SELECT 'addresses',        count(*) FROM addresses
UNION ALL SELECT 'vehicle_brands',   count(*) FROM vehicle_brands
UNION ALL SELECT 'vehicle_models',   count(*) FROM vehicle_models
UNION ALL SELECT 'vehicles',         count(*) FROM vehicles
UNION ALL SELECT 'vehicle_images',   count(*) FROM vehicle_images
UNION ALL SELECT 'bookings',        count(*) FROM bookings
UNION ALL SELECT 'payments',        count(*) FROM payments
UNION ALL SELECT 'payment_transactions', count(*) FROM payment_transactions
UNION ALL SELECT 'refunds',         count(*) FROM refunds
UNION ALL SELECT 'vehicle_reviews', count(*) FROM vehicle_reviews
UNION ALL SELECT 'owner_reviews',   count(*) FROM owner_reviews
UNION ALL SELECT 'blocked_dates',   count(*) FROM blocked_dates
ORDER BY table_name;

-- ---------------------------------------------------------------------------
-- 1. Referential integrity spot-checks (should all be 0)
-- ---------------------------------------------------------------------------
SELECT
    (SELECT count(*) FROM vehicles v       WHERE NOT EXISTS (SELECT 1 FROM users u WHERE u.id = v.owner_id))    AS orphan_vehicle_owners,
    (SELECT count(*) FROM bookings b      WHERE NOT EXISTS (SELECT 1 FROM vehicles v WHERE v.id = b.vehicle_id)) AS orphan_booking_vehicles,
    (SELECT count(*) FROM bookings b      WHERE NOT EXISTS (SELECT 1 FROM users u WHERE u.id = b.customer_id))   AS orphan_booking_customers,
    (SELECT count(*) FROM vehicle_reviews r WHERE NOT EXISTS (SELECT 1 FROM vehicles v WHERE v.id = r.vehicle_id)) AS orphan_review_vehicles;

-- ---------------------------------------------------------------------------
-- 2. Money invariants (should all be 0)
-- ---------------------------------------------------------------------------
SELECT
    (SELECT count(*) FROM bookings WHERE total_amount <> base_amount + tax_amount + delivery_amount) AS booking_total_mismatches,
    (SELECT count(*) FROM payments WHERE amount <= 0)                                              AS nonpositive_payments,
    (SELECT count(*) FROM refunds WHERE amount < 0 OR cancellation_charge < 0)                     AS negative_refund_parts;

-- ---------------------------------------------------------------------------
-- 3. Guard proof: the overlap trigger blocks a conflicting booking
--    We pick a vehicle with a confirmed booking (the Fortuner, v2) and try to
--    book a window that overlaps its confirmed rental. Expect it to be rejected.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    clash_count INTEGER;
BEGIN
    BEGIN
        INSERT INTO bookings
          (vehicle_id, customer_id, starts_at, ends_at, rental_days,
           base_amount, tax_amount, delivery_amount, total_amount, status)
        VALUES
          ('50000000-0000-0000-0000-000000000002',
           '40000000-0000-0000-0000-000000000001',
           (CURRENT_DATE + 6)::timestamptz, (CURRENT_DATE + 9)::timestamptz, 3,
           13500.00, 1620.00, 250.00, 15370.00, 'confirmed');
        clash_count := 1;
    EXCEPTION
        WHEN unique_violation THEN clash_count := 0;   -- guard fired: good
    END;
    IF clash_count = 0 THEN
        RAISE NOTICE 'PASS: overlapping confirmed booking was rejected by trigger';
    ELSE
        RAISE EXCEPTION 'FAIL: overlapping booking was NOT rejected — trigger missing';
    END IF;
END
$$;

-- ---------------------------------------------------------------------------
-- 4. Guard proof: a NON-overlapping window is accepted, then rolled back.
-- ---------------------------------------------------------------------------
DO $$
DECLARE
    test_id UUID;
BEGIN
    INSERT INTO bookings
      (vehicle_id, customer_id, starts_at, ends_at, rental_days,
       base_amount, tax_amount, delivery_amount, total_amount, status)
    VALUES
      ('50000000-0000-0000-0000-000000000002',
       '40000000-0000-0000-0000-000000000001',
       (CURRENT_DATE + 12)::timestamptz, (CURRENT_DATE + 14)::timestamptz, 2,
       9000.00, 1080.00, 250.00, 10330.00, 'confirmed')
    RETURNING id INTO test_id;

    RAISE NOTICE 'PASS: non-overlapping booking accepted (id %)', test_id;
    DELETE FROM bookings WHERE id = test_id;   -- leave no test data behind
END
$$;

-- ---------------------------------------------------------------------------
-- 5. Guard proof: refund split cannot exceed the payment amount
-- ---------------------------------------------------------------------------
DO $$
DECLARE blocked INTEGER;
BEGIN
    BEGIN
        INSERT INTO refunds
          (payment_id, booking_id, amount, cancellation_charge, currency, reason)
        VALUES
          ('90000000-0000-0000-0000-000000000001',
           '60000000-0000-0000-0000-000000000001',
           20410.00, 20410.00, 'INR', 'test: split exceeds payment');
        blocked := 0;
    EXCEPTION
        WHEN check_violation THEN blocked := 1;
    END;
    IF blocked = 1 THEN
        RAISE NOTICE 'PASS: over-sized refund split rejected by trigger';
    ELSE
        RAISE EXCEPTION 'FAIL: over-sized refund split was allowed — trigger missing';
    END IF;
END
$$;

-- ---------------------------------------------------------------------------
-- 6. Derived ratings actually compute (BMW should show 4.5 / 2 reviews)
-- ---------------------------------------------------------------------------
SELECT vehicle_id, rating, review_count
FROM vehicle_ratings
ORDER BY vehicle_id
LIMIT 5;

-- ---------------------------------------------------------------------------
-- 7. Availability calendar + free-check helper
-- ---------------------------------------------------------------------------
SELECT vehicle_id, starts_at, ends_at, source
FROM vehicle_availability
ORDER BY vehicle_id, starts_at
LIMIT 12;

SELECT is_vehicle_available(
         '50000000-0000-0000-0000-000000000004',
         (CURRENT_DATE + 3)::timestamptz,
         (CURRENT_DATE + 6)::timestamptz) AS tesla_free_3_to_6_days_out;

\echo 'All verification checks completed.'
