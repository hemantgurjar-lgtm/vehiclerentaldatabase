-- ============================================================================
--  DriveNest — derived views
--  Runs AFTER schema.sql + constraints.sql + indexes.sql.
--
--  Ratings are NEVER stored on vehicles; they are always computed here so a
--  new review changes the number immediately (no stale denormalized value).
--  The availability "calendar" is the union of holds + explicit blocks.
-- ============================================================================

BEGIN;

-- Vehicle star rating + review count, ready to join for cards / detail pages.
CREATE OR REPLACE VIEW vehicle_ratings AS
SELECT
    v.id  AS vehicle_id,
    ROUND(AVG(r.rating)::numeric, 1)  AS rating,
    COUNT(r.id)::int                  AS review_count
FROM vehicles v
LEFT JOIN vehicle_reviews r ON r.vehicle_id = v.id
GROUP BY v.id;

-- Owner star rating (from owner_reviews), coalesced to 0 when brand-new.
CREATE OR REPLACE VIEW owner_ratings AS
SELECT
    o.user_id AS owner_id,
    ROUND(AVG(r.rating)::numeric, 1) AS rating,
    COUNT(r.id)::int                 AS review_count
FROM owners o
LEFT JOIN owner_reviews r ON r.owner_id = o.user_id
GROUP BY o.user_id;

-- The full availability calendar for one vehicle: explicit blocks plus every
-- confirmed/active booking. One query returns "all busy windows."
CREATE OR REPLACE VIEW vehicle_availability AS
SELECT
    b.vehicle_id,
    b.starts_at,
    b.ends_at,
    'booking' AS source
FROM bookings b
WHERE b.status IN ('confirmed','active')
UNION ALL
SELECT
    d.vehicle_id,
    (d.from_date)::timestamptz AS starts_at,
    (d.to_date + 1)::timestamptz AS ends_at,   -- to_date is inclusive
    'blocked' AS source
FROM blocked_dates d;

-- Convenience helper: is a vehicle free for a given window?
CREATE OR REPLACE FUNCTION is_vehicle_available(
    p_vehicle uuid, p_start timestamptz, p_end timestamptz
) RETURNS boolean
LANGUAGE sql
STABLE
AS $$
    SELECT NOT EXISTS (
        SELECT 1
        FROM vehicle_availability a
        WHERE a.vehicle_id = p_vehicle
          AND a.starts_at < p_end
          AND a.ends_at   > p_start
    );
$$;

COMMIT;
