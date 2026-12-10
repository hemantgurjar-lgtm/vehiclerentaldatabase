# vehicle-rental-database

The PostgreSQL database design for the **DriveNest Vehicle Rental Platform**
(React + TypeScript frontend already built; Laravel backend coming next).
This repository holds **only** the database design and DDL — no backend code,
no frontend changes, no Git init yet.

---

## Contents

```
vehicle-rental-database/
├── docs/
│   ├── database-design.md    # WHY: architecture & trade-offs
│   ├── er-diagram.md         # Mermaid ER diagrams (matches the schema)
│   ├── relationships.md      # full 1:1 / 1:many / many:many map
│   └── data-dictionary.md    # every column, type & constraint
├── schema/
│   ├── schema.sql            # all tables + inline CHECK/UNIQUE/FK constraints
│   ├── constraints.sql       # updated_at triggers + overlap/refund/extension guards
│   ├── indexes.sql          # B-tree / GiST / partial indexes
│   └── views.sql            # derived ratings + availability calendar & function
├── seed/
│   └── sample-data.sql       # realistic synthetic data, mirrors the frontend
└── verify.sql               # run after loading: sanity checks + guard proofs
```

## Prerequisites

- **PostgreSQL 13+** (for built-in `gen_random_uuid()`). On 10–12, first run
  `CREATE EXTENSION IF NOT EXISTS pgcrypto;` before `schema.sql`.
- A database, e.g. `createdb drivetest` or one created in your Postgres GUI.

> This repo assumes **no** Postgres server is pre-installed. Install PG 13+
> first (or use Docker: `docker run -e POSTGRES_PASSWORD=pw -p 5432:5432 -d
> postgres:16`).

## Load order (important)

Run each file **in this order**, in the same database, each wrapped in a
transaction (they already contain `BEGIN; ... COMMIT;`):

```bash
# 1. structure
psql -d drivetest -f schema/schema.sql
# 2. behavioural constraints & triggers
psql -d drivetest -f schema/constraints.sql
# 3. indexes
psql -d drivetest -f schema/indexes.sql
# 4. derived views + availability function
psql -d drivetest -f schema/views.sql
# 5. sample data (only after the schema is in place)
psql -d drivetest -f seed/sample-data.sql
# 6. sanity checks + proof that the overlap guard actually fires
psql -d drivetest -f verify.sql
```

Or in one shot:

```bash
for f in schema/schema.sql schema/constraints.sql schema/indexes.sql \
         schema/views.sql seed/sample-data.sql verify.sql; do
  echo ">> $f"; psql -d drivetest -f "$f"
done
```

## Try the availability guard

Once loaded, you can confirm the overlap prevention works:

```sql
-- Should FAIL (a confirmed Fortuner booking already holds days 5–9):
-- replace 50000000-...-0002 with the Fortuner's real UUID first:
INSERT INTO bookings
  (vehicle_id, customer_id, starts_at, ends_at, rental_days,
   base_amount, tax_amount, delivery_amount, total_amount, status)
VALUES
  ('50000000-0000-0000-0000-000000000002',
   '40000000-0000-0000-0000-000000000001',
   (CURRENT_DATE + 6)::timestamptz, (CURRENT_DATE + 9)::timestamptz, 3,
   13500.00, 1620.00, 250.00, 15370.00, 'confirmed');
-- → ERROR:  Booking for vehicle ... conflicts with existing booking ...
```

A non-overlapping window (e.g. `CURRENT_DATE + 10` → `+12`) succeeds instead.

## Query examples

```sql
-- Free vehicles in a city, cheapest first, approved only:
SELECT v.title, v.base_price_per_day, vr.rating, vr.review_count
FROM vehicles v
JOIN vehicle_ratings vr ON vr.vehicle_id = v.id
WHERE v.approval_status = 'approved'
  AND v.location_id = '80000000-0000-0000-0000-000000000001'
ORDER BY v.base_price_per_day;

-- Is the Tesla free 3–6 days from now?
SELECT is_vehicle_available(
         '50000000-0000-0000-0000-000000000004',
         (CURRENT_DATE + 3)::timestamptz,
         (CURRENT_DATE + 6)::timestamptz) AS free;
```

## Laravel compatibility

- Plural snake_case table names, `created_at`/`updated_at` timestamps,
  UUID keys, and a ready `personal_access_tokens` table → drops into Laravel
  11 / Sanctum with minimal model setup.
- Status columns are `VARCHAR` + CHECK (not PG ENUM), so they map cleanly to
  PHP enums with a `Cast` — easy to extend without `ALTER TYPE`.
- **When building `vehicle-rental-backend`**, generate its migrations from the
  DDL in this repo so the two can't drift. Keep migrations in that repo, not
  here.

## Rules honored

Separate folder (not inside the frontend) · PostgreSQL + normalization +
PKs/FKs/UNIQUE/CHECK + indexes + transactions · no card/CVV stored · document
files kept as storage references, not in tables · no Laravel code · no Git
init · no changes to the frontend.
