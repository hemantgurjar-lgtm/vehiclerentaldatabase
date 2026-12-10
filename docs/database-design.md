# Database Design — Vehicle Rental Platform (DriveNest)

PostgreSQL schema for a two-sided vehicle rental marketplace. This document
explains **why** the schema is shaped the way it is. The executable DDL lives
in `schema/`; the relationship map lives in `docs/relationships.md` and
`docs/er-diagram.md`; every column is described in `docs/data-dictionary.md`.

---

## 1. Target platform

| Concern         | Decision                          | Rationale |
|-----------------|-----------------------------------|-----------|
| Database        | PostgreSQL **13+**                | Built-in `gen_random_uuid()`, JSONB, GiST, rich CHECK constraints. On PG 10–12 add `CREATE EXTENSION pgcrypto;` instead. |
| Character set   | UTF-8                             | Names/addresses carry non-ASCII. |
| Money           | `NUMERIC(12,2)` + `CHAR(3)` currency | Exact decimal arithmetic. `FLOAT` is never used for money; locale-bound `MONEY` is avoided for portability. |
| IDs             | `UUID` (v4)                       | Collision-safe, client-preparable, and the single consistent PK type the spec asked for. |
| Status fields   | `VARCHAR` + `CHECK IN (...)`      | **Deliberately not `CREATE TYPE ... AS ENUM`.** PG enums are hard to extend (add a value later = alter the type, locks the column). A check constraint is trivial to widen and maps cleanly to a Laravel PHP enum / cast. |
| Timestamps      | `TIMESTAMPTZ` for absolute time, `DATE` for calendar dates | A booking window is an absolute instant (`starts_at`), but "blocked dates" and document expiry are calendar days. |
| Audit           | `created_at` / `updated_at` on every mutable table | `updated_at` is maintained by a trigger (see `constraints.sql`). |
| Framework       | Laravel 11 + Sanctum              | Naming is snake_case, table names are plural, and a `personal_access_tokens` table ships here so the backend only writes models + controllers. **No Laravel files live in this repo** — migrations will be generated from this schema later. |

## 2. Normalization choices

The vehicle listing is normalized into **taxonomy tables** instead of one
wide `vehicles` table with free-text `make`/`model`:

```
vehicle_categories (car|bike)
        └── vehicle_brands        └── vehicle_models
        └── vehicle_body_types
                                       └── vehicles (one row per physical unit)
```

This keeps `vehicles` focused on the *physical, rentable unit* (price, status,
mileage, features) while brand/model/category remain clean, referential, and
filterable. `vehicles.title` is a display name; the machine-readable identity
is `model_id` + `body_type_id`.

- **`features`** is `JSONB` (an ordered list of option tags). It is not
  filtered on in queries, so a relational `vehicle_features` pivot would add
  tables for no read benefit.
- **Ratings are never stored.** `vehicle.rating` / `reviewCount` in the
  frontend are *derived*. Here they come from the `vehicle_ratings` view
  (`AVG` + `COUNT` over `vehicle_reviews`). This is the single most important
  normalization decision: it means the star rating can never drift out of sync
  with the reviews. Same for `owner_ratings`.

## 3. The user model (marketplace pattern)

One `users` table for every human account, plus **1:1 satellite tables**
`customers`, `owners`, `admins` that carry role-specific fields. Benefits:

- A person who is *both* a customer and an owner holds one `users` row and two
  satellite rows — no duplicated emails/phones, and a clean join for
  "my rentals" and "my fleet" on the same account.
- `user_roles` (many-to-many) + `roles` + `permissions` +
  `role_permissions` give a full RBAC layer that an admin UI can actually use
  (Module I), while the 1:1 satellites keep the happy path fast.
- **Sanctum-ready:** `users.password`, `users.remember_token`,
  `users.email_verified_at`, and a `personal_access_tokens` table are all
  present so the Laravel auth scaffold works with zero extra migrations.

## 4. Booking & availability (the careful part)

The spec called out: *prevent overlapping bookings for the same vehicle.*

**Range model.** Each booking stores one `starts_at` and one `ends_at`
(`TIMESTAMPTZ`, inclusive start / exclusive end). Two windows overlap when
`a.starts_at < b.ends_at AND a.ends_at > a.starts_at` (half-open test, no
boundary bugs).

**Why a trigger, not an exclusion constraint.** A `EXCLUDE USING
gist(...)` constraint cannot express "but only for non-cancelled bookings" —
a cancelled booking must **release** the dates so the vehicle can be re-booked.
An exclusion constraint can't ignore rows. A `BEFORE INSERT OR UPDATE` trigger
can: it only counts other bookings whose `status IN ('confirmed','active')`
(the "holding" statuses). `pending` and `completed` don't block; `cancelled`
explicitly unblocks. See `prevent_booking_overlap()` in `constraints.sql`.

**Blocked dates** (`blocked_dates`) model owner-side unavailability (service,
personal travel) as `DATE` ranges. The full busy-calendar is the union of
holding bookings + blocks, exposed by the `vehicle_availability` view and the
`is_vehicle_available(vehicle, start, end)` function so the availability page
and the booking guard share one source of truth.

**Price snapshot.** A booking stores its own `base_amount/tax_amount/
delivery_amount/total_amount`. If the vehicle's list price changes later, the
customer's already-quoted total is preserved (a hard requirement — see
`bookings_total_matches`).

## 5. Payments & refunds (security-critical)

- **No card data, ever.** Only gateway references
  (`razorpay_payment_id`, `razorpay_order_id`) and amounts are stored. Card
  numbers / CVV / PAN are handled solely by Razorpay; the platform never
  touches them. This is a PCI scope decision: keeping us out of "primary
  account number" custody.
- `payments` (one per attempt, `1:many` to a booking) → `payment_transactions`
  (an **append-only ledger** of every gateway event, `1:many` to a payment).
  The ledger is what an audit or dispute trace reads.
- `refunds` splits the returned amount from the retained
  `cancellation_charge`, and a trigger
  (`refund_split_within_payment`) enforces that refund + charge ≤ what was
  paid, while `refund_requires_paid_payment` refuses to refund a
  non-captured payment.

## 6. Documents & verification

Vehicle and customer documents (`vehicle_documents`, `customer_documents`)
store a **`file_ref` (a storage path), never the binary**. Files live in
object storage / disk; the DB records `doc_type`, `status`, `expires_at`, and
who verified it (`verified_by` → an admin). This keeps the database small and
the verification state queryable (e.g. "all expired insurances" drives the
`vehicle.status = maintenance` workflow).

## 7. Module → table map

| Spec module | Tables |
|---|---|
| A. User Management | `users`, `roles`, `permissions`, `user_roles`, `role_permissions`, `customers`, `owners`, `admins`, `personal_access_tokens` |
| B. Vehicle Management | `vehicle_categories`, `vehicle_brands`, `vehicle_models`, `vehicle_body_types`, `vehicles`, `vehicle_images` |
| C. Location Management | `locations`, `addresses` |
| D. Availability Management | `blocked_dates` (+ `bookings` holds; see `vehicle_availability` view) |
| E. Booking Management | `bookings`, `booking_status_log`, `booking_extensions` |
| F. Payment Management | `payments`, `payment_transactions`, `refunds` |
| G. Document Verification | `vehicle_documents`, `customer_documents` |
| H. Reviews & Ratings | `vehicle_reviews`, `owner_reviews` (+ `vehicle_ratings` / `owner_ratings` views) |
| I. Admin Management | `admin_activities`, `booking_status_log`, `role_permissions` matrix, ratings/report views |

## 8. Indexing strategy (full detail in `schema/indexes.sql`)

- **Every FK column** gets a B-tree index so joins stay fast.
- **Hot filter/sort** on `vehicles` (city + price, approved only) is a
  partial composite index.
- **`bookings`** (the busiest table): indexes on `vehicle_id`,
  `customer_id`, `status`, plus time-ordered composites for "my bookings" and
  "vehicle timeline". A **GiST range index** over `tstzrange(starts_at,
  ends_at)` accelerates availability overlap queries.
- **Partial indexes** for rare-but-critical states (e.g. only `cancelled`
  bookings, only `expired` document expiries).

## 9. Consistency & transactions

- Each DDL file and the seed run inside `BEGIN; ... COMMIT;`. A failed
  statement rolls back the whole file — you never get a half-created schema.
- Cross-row invariants that a single-row `CHECK` can't express (booking
  overlap, refund ≤ payment, extension must extend) are enforced by **triggers**,
  not by application code, so the rule can't be bypassed by forgetting to
  check it in the API layer.
- FK `ON DELETE` semantics are chosen per relationship: `RESTRICT` where a
  row is referenced (you can't delete a vehicle that has bookings), `CASCADE`
  on owned child rows (delete the vehicle, its images/docs/dead bookings fall
  with it), `SET NULL` where the parent is optional (a vehicle without a city).

## 10. What this repo does *not* contain

Per the project rules: no Laravel migrations, no PHP, no Git init, and no
frontend changes. This folder is the **single source of truth for the
database shape**. When `vehicle-rental-backend` is built, its migrations are
generated *from* these DDL files so the two never diverge.
