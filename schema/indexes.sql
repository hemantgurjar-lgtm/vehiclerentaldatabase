-- ============================================================================
--  DriveNest — indexes
--  Runs AFTER schema.sql + constraints.sql.
--
--  Indexing strategy (documented in docs/database-design.md):
--   * B-tree on every FK column (Postgres auto-creates some, we make the
--     important ones explicit and add composite ones for hot queries).
--   * A GIST range index on bookings supports the "is this vehicle free on
--     these dates?" availability query efficiently.
--   * Partial indexes for the rare-but-important states.
-- ============================================================================

BEGIN;

-- ---- lookups that every page/list hits -----------------------------------
CREATE INDEX IF NOT EXISTS ix_vehicles_owner          ON vehicles (owner_id);
CREATE INDEX IF NOT EXISTS ix_vehicles_model          ON vehicles (model_id);
CREATE INDEX IF NOT EXISTS ix_vehicles_location       ON vehicles (location_id);
CREATE INDEX IF NOT EXISTS ix_vehicles_op_status      ON vehicles (operational_status);
CREATE INDEX IF NOT EXISTS ix_vehicles_approval       ON vehicles (approval_status);

-- Hot search/filter/sort: find vehicles in a city, approved, then by price.
CREATE INDEX IF NOT EXISTS ix_vehicles_city_price
    ON vehicles (location_id, base_price_per_day)
    WHERE approval_status = 'approved';

CREATE INDEX IF NOT EXISTS ix_vehicles_price          ON vehicles (base_price_per_day);

-- Reviews listing (per vehicle, newest first).
CREATE INDEX IF NOT EXISTS ix_vehicle_reviews_vehicle  ON vehicle_reviews (vehicle_id, created_at DESC);
CREATE INDEX IF NOT EXISTS ix_owner_reviews_owner     ON owner_reviews (owner_id, created_at DESC);

-- ---- bookings (the busiest table) ----------------------------------------
CREATE INDEX IF NOT EXISTS ix_bookings_vehicle        ON bookings (vehicle_id);
CREATE INDEX IF NOT EXISTS ix_bookings_customer       ON bookings (customer_id);
CREATE INDEX IF NOT EXISTS ix_bookings_status         ON bookings (status);
CREATE INDEX IF NOT EXISTS ix_bookings_customer_time  ON bookings (customer_id, starts_at DESC);
CREATE INDEX IF NOT EXISTS ix_bookings_vehicle_time   ON bookings (vehicle_id, starts_at);

-- Availability guard: the overlap query is
--   WHERE vehicle_id = ? AND status IN ('confirmed','active')
--     AND starts_at < ? AND ends_at > ?
-- A partial B-tree on (vehicle_id, starts_at, ends_at) over just the holding
-- statuses lets the planner prune by vehicle and by the time range in one
-- index. (A GiST range index on tstzrange(starts_at,ends_at,'[)') is an
-- alternative for pure range-scan workloads — commented out to keep the
-- default build portable:
--   CREATE INDEX ix_bookings_range_gist
--       ON bookings USING gist (tstzrange(starts_at, ends_at, '[)'));
CREATE INDEX IF NOT EXISTS ix_bookings_holds_by_vehicle
    ON bookings (vehicle_id, starts_at, ends_at)
    WHERE status IN ('confirmed','active');

-- ---- documents / verification --------------------------------------------
CREATE INDEX IF NOT EXISTS ix_vehicle_docs_vehicle    ON vehicle_documents (vehicle_id);
CREATE INDEX IF NOT EXISTS ix_vehicle_docs_status     ON vehicle_documents (status);
CREATE INDEX IF NOT EXISTS ix_customer_docs_user      ON customer_documents (user_id);

-- ---- payments / refunds ---------------------------------------------------
CREATE INDEX IF NOT EXISTS ix_payments_booking        ON payments (booking_id);
CREATE INDEX IF NOT EXISTS ix_payments_status         ON payments (status);
CREATE INDEX IF NOT EXISTS ix_payment_txn             ON payment_transactions (payment_id, at);
CREATE INDEX IF NOT EXISTS ix_refunds_payment         ON refunds (payment_id);
CREATE INDEX IF NOT EXISTS ix_refunds_booking         ON refunds (booking_id);

-- ---- RBAC -----------------------------------------------------------------
CREATE INDEX IF NOT EXISTS ix_user_roles_role         ON user_roles (role_id);
CREATE INDEX IF NOT EXISTS ix_role_permissions_perm   ON role_permissions (permission_id);

-- ---- misc FKs / audit -----------------------------------------------------
CREATE INDEX IF NOT EXISTS ix_vehicle_images_vehicle  ON vehicle_images (vehicle_id, sort_order);
CREATE INDEX IF NOT EXISTS ix_blocked_vehicle_range   ON blocked_dates (vehicle_id, from_date, to_date);
CREATE INDEX IF NOT EXISTS ix_extensions_booking      ON booking_extensions (booking_id, status);
CREATE INDEX IF NOT EXISTS ix_status_log_booking      ON booking_status_log (booking_id, at);
CREATE INDEX IF NOT EXISTS ix_admin_actions_admin     ON admin_activities (admin_id, at DESC);
CREATE INDEX IF NOT EXISTS ix_addresses_location      ON addresses (location_id);
CREATE INDEX IF NOT EXISTS ix_customer_docs_status    ON customer_documents (status);
CREATE INDEX IF NOT EXISTS ix_vehicle_docs_expiry     ON vehicle_documents (expires_at)
    WHERE expires_at IS NOT NULL;

COMMIT;
