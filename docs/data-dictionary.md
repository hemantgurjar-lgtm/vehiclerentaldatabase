# Data Dictionary

Column-level reference for every table. Types are the exact PostgreSQL types
from `schema/schema.sql`. "Notes" records constraints (CHECK, UNIQUE) and the
default. **Legend:** `PK` primary key · `FK` foreign key · `UQ` unique.

Conventions: money is `NUMERIC(12,2)` with a separate `currency CHAR(3)` (default
`'INR'`); all absolute time is `TIMESTAMPTZ`; every mutable table has
`created_at` (default `now()`) and `updated_at` (trigger-maintained).

---

## users
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | `gen_random_uuid()` |
| name | VARCHAR(120) | NOT | |
| email | VARCHAR(190) | NOT, UQ | email-format CHECK |
| phone | VARCHAR(24) | yes, UQ | E.164-ish, nullable |
| password | VARCHAR(255) | yes | nullable for SSO/OAuth |
| email_verified_at | TIMESTAMPTZ | yes | |
| remember_token | VARCHAR(100) | yes | Laravel session auth |
| avatar_path | VARCHAR(512) | yes | storage path |
| status | VARCHAR(20) | NOT | `active\|suspended\|deleted` |
| created_at / updated_at | TIMESTAMPTZ | NOT | |

## customers (1:1 users)
| Column | Type | Null | Notes |
|---|---|---|---|
| user_id | UUID | PK, FK→users | CASCADE |
| license_number | VARCHAR(40) | yes | `length ≥ 6` CHECK |
| created_at / updated_at | TIMESTAMPTZ | NOT | |

## owners (1:1 users)
| Column | Type | Null | Notes |
|---|---|---|---|
| user_id | UUID | PK, FK→users | CASCADE |
| business_name | VARCHAR(120) | NOT | |
| about | TEXT | yes | |
| is_verified | BOOLEAN | NOT, default `false` | |
| created_at / updated_at | TIMESTAMPTZ | NOT | |

## admins (1:1 users)
| Column | Type | Null | Notes |
|---|---|---|---|
| user_id | UUID | PK, FK→users | CASCADE |
| title | VARCHAR(120) | yes | |
| is_super | BOOLEAN | NOT, default `false` | |
| created_at / updated_at | TIMESTAMPTZ | NOT | |

## roles
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| name | VARCHAR(50) | NOT | non-empty CHECK |
| slug | VARCHAR(50) | NOT, UQ | `customer\|owner\|admin` |
| description | VARCHAR(255) | yes | |
| created_at | TIMESTAMPTZ | NOT | |

## permissions
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| name | VARCHAR(100) | NOT | |
| slug | VARCHAR(100) | NOT, UQ | e.g. `bookings.create` |
| description | VARCHAR(255) | yes | |

## user_roles  (join: users ⇄ roles)
| Column | Type | Null | Notes |
|---|---|---|---|
| user_id | UUID | PK, FK | CASCADE |
| role_id | UUID | PK, FK | CASCADE |
| assigned_at | TIMESTAMPTZ | NOT | |

## role_permissions  (join: roles ⇄ permissions)
| Column | Type | Null | Notes |
|---|---|---|---|
| role_id | UUID | PK, FK→roles | CASCADE |
| permission_id | UUID | PK, FK→permissions | CASCADE |

## personal_access_tokens  (Sanctum)
| Column | Type | Null | Notes |
|---|---|---|---|
| id | BIGINT | PK | identity |
| tokenable_type | VARCHAR(80) | NOT | e.g. `App\Models\User` |
| tokenable_id | UUID | NOT | → users.id |
| name | VARCHAR(255) | NOT | |
| token | VARCHAR(64) | NOT, UQ | 40-hex or 80-hex |
| abilities | JSONB | NOT, default `[]` | array of abilities |
| last_used_at / expires_at | TIMESTAMPTZ | yes | |
| created_at / updated_at | TIMESTAMPTZ | yes | |

## locations
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| name | VARCHAR(120) | NOT | `UQ (name, country)` |
| country | CHAR(3) | NOT, default `IN` | ISO-3166-1 |
| latitude | DOUBLE PRECISION | yes | −90..90 CHECK |
| longitude | DOUBLE PRECISION | yes | −180..180 CHECK |
| created_at | TIMESTAMPTZ | NOT | |

## addresses
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| location_id | UUID | NOT, FK→locations | CASCADE |
| label | VARCHAR(160) | yes | "Home", "Gates"… |
| line1 | VARCHAR(160) | NOT | |
| line2 | VARCHAR(160) | yes | |
| pincode | CHAR(6) | yes | 6-digit CHECK |
| latitude / longitude | DOUBLE PRECISION | yes | range CHECK |
| created_at / updated_at | TIMESTAMPTZ | NOT | |

## vehicle_categories
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| name | VARCHAR(30) | NOT | `car\|bike` CHECK |
| slug | VARCHAR(30) | NOT, UQ | |

## vehicle_brands
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| name | VARCHAR(80) | NOT | |
| slug | VARCHAR(80) | NOT, UQ | |

## vehicle_models
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| brand_id | UUID | NOT, FK→vehicle_brands | RESTRICT |
| category_id | UUID | NOT, FK→vehicle_categories | RESTRICT |
| name | VARCHAR(80) | NOT | |
| slug | VARCHAR(100) | NOT, UQ | |
| created_at | TIMESTAMPTZ | NOT | |

## vehicle_body_types
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| category_id | UUID | NOT, FK→vehicle_categories | CASCADE |
| name | VARCHAR(40) | NOT | `UQ (category_id, name)` |
| slug | VARCHAR(40) | NOT, UQ | |

## vehicles
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| owner_id | UUID | NOT, FK→users | RESTRICT |
| model_id | UUID | NOT, FK→vehicle_models | RESTRICT |
| body_type_id | UUID | yes, FK | SET NULL |
| location_id | UUID | yes, FK→locations | SET NULL |
| title | VARCHAR(120) | NOT | display name |
| description | TEXT | yes | |
| base_price_per_day | NUMERIC(12,2) | NOT | `> 0` CHECK |
| currency | CHAR(3) | NOT, default `INR` | |
| mileage | VARCHAR(20) | yes | unit-agnostic string |
| fuel | VARCHAR(20) | NOT | `Petrol\|Diesel\|Electric\|Hybrid\|CNG\|LPG` |
| transmission | VARCHAR(12) | NOT | `Automatic\|Manual` |
| seats | SMALLINT | NOT | 1..10 CHECK |
| features | JSONB | NOT, default `[]` | array of option tags |
| operational_status | VARCHAR(20) | NOT, default `available` | `available\|rented\|maintenance` |
| approval_status | VARCHAR(20) | NOT, default `pending` | `pending\|approved\|rejected` |
| created_at / updated_at | TIMESTAMPTZ | NOT | |

## vehicle_images
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| vehicle_id | UUID | NOT, FK | CASCADE |
| path | VARCHAR(512) | NOT | storage path/URL, non-empty |
| sort_order | SMALLINT | NOT, default `0` | |
| is_primary | BOOLEAN | NOT, default `false` | |
| created_at | TIMESTAMPTZ | NOT | |

## vehicle_documents
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| vehicle_id | UUID | NOT, FK | CASCADE |
| doc_type | VARCHAR(30) | NOT | `RC\|Insurance\|Fitness Certificate\|Owner ID Proof` |
| file_ref | VARCHAR(512) | NOT | storage reference (never the file) |
| status | VARCHAR(15) | NOT, default `pending` | `pending\|verified\|rejected\|expired` |
| submitted_at | TIMESTAMPTZ | NOT, default `now()` | |
| expires_at | DATE | yes | calendar day |
| verified_by | UUID | yes, FK→users | SET NULL, an admin |
| verified_at | TIMESTAMPTZ | yes | |

## customer_documents
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| user_id | UUID | NOT, FK→customers.user_id | CASCADE |
| doc_type | VARCHAR(30) | NOT | `Driving License\|Government ID\|Address Proof` |
| file_ref | VARCHAR(512) | NOT | storage reference |
| status | VARCHAR(15) | NOT, default `pending` | `pending\|verified\|rejected\|expired` |
| submitted_at | TIMESTAMPTZ | NOT, default `now()` | |
| expires_at | DATE | yes | |
| verified_by | UUID | yes, FK→users | SET NULL |
| verified_at | TIMESTAMPTZ | yes | |

## blocked_dates
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| vehicle_id | UUID | NOT, FK | CASCADE |
| from_date | DATE | NOT | `to_date ≥ from_date` CHECK |
| to_date | DATE | NOT | inclusive |
| reason | VARCHAR(120) | yes | non-empty CHECK |
| created_by | UUID | NOT, FK→users | SET NULL |
| created_at | TIMESTAMPTZ | NOT | |

## bookings
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| vehicle_id | UUID | NOT, FK | RESTRICT |
| customer_id | UUID | NOT, FK→users | RESTRICT |
| pickup_address_id | UUID | yes, FK | SET NULL |
| drop_address_id | UUID | yes, FK | SET NULL |
| starts_at | TIMESTAMPTZ | NOT | `ends_at > starts_at` |
| ends_at | TIMESTAMPTZ | NOT | inclusive-end / exclusive |
| rental_days | INTEGER | NOT | `> 0` |
| base_amount | NUMERIC(12,2) | NOT | price snapshot |
| tax_amount | NUMERIC(12,2) | NOT, default `0` | |
| delivery_amount | NUMERIC(12,2) | NOT, default `0` | |
| total_amount | NUMERIC(12,2) | NOT | `= base+tax+delivery` CHECK |
| currency | CHAR(3) | NOT, default `INR` | |
| status | VARCHAR(15) | NOT, default `pending` | `pending\|confirmed\|active\|completed\|cancelled` |
| cancelled_at | TIMESTAMPTZ | yes | set when cancelled |
| cancellation_reason | VARCHAR(60) | yes | required if cancelled (CHECK) |
| refund_amount | NUMERIC(12,2) | yes | `≥ 0` |
| created_at / updated_at | TIMESTAMPTZ | NOT | |

## booking_status_log
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| booking_id | UUID | NOT, FK | CASCADE |
| from_status | VARCHAR(15) | yes | |
| to_status | VARCHAR(15) | NOT | status CHECK |
| note | TEXT | yes | |
| changed_by | UUID | yes, FK→users | SET NULL |
| at | TIMESTAMPTZ | NOT | |

## booking_extensions
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| booking_id | UUID | NOT, FK | CASCADE |
| new_ends_at | TIMESTAMPTZ | NOT | must extend, trigger-enforced |
| extra_days | INTEGER | NOT | `> 0` |
| extra_amount | NUMERIC(12,2) | NOT | |
| status | VARCHAR(15) | NOT, default `pending` | `pending\|approved\|rejected` |
| requested_at | TIMESTAMPTZ | NOT, default `now()` | |
| processed_at | TIMESTAMPTZ | yes | |
| processed_by | UUID | yes, FK→users | SET NULL |

## payments
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| booking_id | UUID | NOT, FK | RESTRICT |
| amount | NUMERIC(12,2) | NOT | `> 0` |
| currency | CHAR(3) | NOT, default `INR` | |
| method | VARCHAR(30) | NOT | `Razorpay\|UPI\|Card`… |
| status | VARCHAR(15) | NOT, default `pending` | `pending\|authorized\|captured\|failed\|refunded` |
| razorpay_payment_id | VARCHAR(64) | yes, UQ | gateway ref only |
| razorpay_order_id | VARCHAR(64) | yes, UQ | gateway ref only |
| paid_at | TIMESTAMPTZ | yes | |
| created_at / updated_at | TIMESTAMPTZ | NOT | |

## payment_transactions  (append-only ledger)
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| payment_id | UUID | NOT, FK | CASCADE |
| txn_ref | VARCHAR(64) | NOT, UQ | gateway event id |
| txn_type | VARCHAR(15) | NOT | `charge\|refund` |
| amount | NUMERIC(12,2) | NOT | |
| currency | CHAR(3) | NOT, default `INR` | |
| status | VARCHAR(15) | NOT | `initiated\|authorized\|captured\|failed\|refunded` |
| gateway_payload | JSONB | yes | raw event, no PII |
| at | TIMESTAMPTZ | NOT | |

## refunds
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| payment_id | UUID | NOT, FK | RESTRICT, must be refundable (trigger) |
| booking_id | UUID | NOT, FK | RESTRICT |
| amount | NUMERIC(12,2) | NOT | returned to customer, `≥ 0` |
| cancellation_charge | NUMERIC(12,2) | NOT, default `0` | retained, `≥ 0`; refund+charge ≤ paid (trigger) |
| currency | CHAR(3) | NOT, default `INR` | |
| reason | VARCHAR(160) | NOT | |
| status | VARCHAR(15) | NOT, default `pending` | `pending\|processed\|failed\|rejected` |
| processed_at | TIMESTAMPTZ | yes | |

## vehicle_reviews
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| vehicle_id | UUID | NOT, FK | CASCADE |
| customer_id | UUID | NOT, FK→users | CASCADE |
| booking_id | UUID | yes, FK | SET NULL; `UQ (booking_id, customer_id)` |
| rating | SMALLINT | NOT | 1..5 CHECK |
| title | VARCHAR(120) | yes | |
| body | TEXT | yes | non-empty CHECK |
| created_at | TIMESTAMPTZ | NOT | |

## owner_reviews
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| owner_id | UUID | NOT, FK→users | CASCADE |
| customer_id | UUID | NOT, FK→users | CASCADE |
| rating | SMALLINT | NOT | 1..5 CHECK |
| body | TEXT | yes | |
| created_at | TIMESTAMPTZ | NOT | |

## admin_activities
| Column | Type | Null | Notes |
|---|---|---|---|
| id | UUID | PK | |
| admin_id | UUID | NOT, FK→users | CASCADE |
| action | VARCHAR(60) | NOT | `vehicle.approve`, `user.suspend`… |
| target_type | VARCHAR(40) | yes | `vehicle\|user\|booking`… |
| target_id | UUID | yes | polymorphic target |
| metadata | JSONB | yes | |
| at | TIMESTAMPTZ | NOT | |

## Views (read-only, computed)
| Object | Columns / signature |
|---|---|
| `vehicle_ratings` | `vehicle_id, rating (NUMERIC,1dp), review_count INT` |
| `owner_ratings` | `owner_id, rating (NUMERIC,1dp), review_count INT` |
| `vehicle_availability` | `vehicle_id, starts_at, ends_at, source ('booking'\|'blocked')` |
| `is_vehicle_available(p_vehicle, p_start, p_end)` | `BOOLEAN` — true if no hold covers the window |
