# Relationships

The complete relationship map for the DriveNest schema. Cardinalities use
standard notation: `1:1`, `1:many`, `many:many`. "Cascade behaviour" states
what happens to the child rows when the parent is deleted (set by `ON DELETE`
on the foreign key).

## Core relationships

| # | Parent | → | Child | Card. | FK column | Cascade | Meaning |
|---|--------|---|-------|-------|-----------|---------|---------|
| 1 | `users` | → | `customers` | 1:1 | `customers.user_id` | CASCADE | Optional customer profile |
| 2 | `users` | → | `owners` | 1:1 | `owners.user_id` | CASCADE | Optional owner profile |
| 3 | `users` | → | `admins` | 1:1 | `admins.user_id` | CASCADE | Optional admin profile |
| 4 | `users` | ⇄ | `roles` | many:many | via `user_roles` | CASCADE (both) | RBAC assignment |
| 5 | `roles` | ⇄ | `permissions` | many:many | via `role_permissions` | CASCADE | Permission matrix |
| 6 | `users` | → | `personal_access_tokens` | 1:many | `tokenable_id` | — | Sanctum tokens |
| 7 | `users` | → | `vehicles` | 1:many | `vehicles.owner_id` | RESTRICT | Owner's fleet |
| 8 | `users` | → | `bookings` | 1:many | `bookings.customer_id` | RESTRICT | Customer's bookings |
| 9 | `locations` | → | `addresses` | 1:many | `addresses.location_id` | CASCADE | City → address |
| 10 | `locations` | → | `vehicles` | 1:many | `vehicles.location_id` | SET NULL | City of vehicle |
| 11 | `vehicle_categories` | → | `vehicle_models` | 1:many | `vehicle_models.category_id` | RESTRICT | car/bike |
| 12 | `vehicle_categories` | → | `vehicle_body_types` | 1:many | `vehicle_body_types.category_id` | CASCADE | body types per category |
| 13 | `vehicle_brands` | → | `vehicle_models` | 1:many | `vehicle_models.brand_id` | RESTRICT | brand of model |
| 14 | `vehicle_models` | → | `vehicles` | 1:many | `vehicles.model_id` | RESTRICT | model of unit |
| 15 | `vehicle_body_types` | → | `vehicles` | 1:many | `vehicles.body_type_id` | SET NULL | body type (optional) |
| 16 | `vehicles` | → | `vehicle_images` | 1:many | `vehicle_images.vehicle_id` | CASCADE | gallery |
| 17 | `vehicles` | → | `vehicle_documents` | 1:many | `vehicle_documents.vehicle_id` | CASCADE | docs per unit |
| 18 | `vehicles` | → | `bookings` | 1:many | `bookings.vehicle_id` | RESTRICT | rentals of unit |
| 19 | `vehicles` | → | `blocked_dates` | 1:many | `blocked_dates.vehicle_id` | CASCADE | owner blocks |
| 20 | `vehicles` | → | `vehicle_reviews` | 1:many | `vehicle_reviews.vehicle_id` | CASCADE | reviews of unit |
| 21 | `bookings` | → | `payments` | 1:many | `payments.booking_id` | RESTRICT | attempts |
| 22 | `bookings` | → | `booking_status_log` | 1:many | `booking_status_log.booking_id` | CASCADE | lifecycle |
| 23 | `bookings` | → | `booking_extensions` | 1:many | `booking_extensions.booking_id` | CASCADE | extensions |
| 24 | `bookings` | → | `refunds` | 1:many | `refunds.booking_id` | RESTRICT | refunds |
| 25 | `bookings` | ⇢ | `vehicle_reviews` | 0..1:many | `vehicle_reviews.booking_id` | SET NULL | review linked to a rental |
| 26 | `payments` | → | `payment_transactions` | 1:many | `payment_transactions.payment_id` | CASCADE | gateway events |
| 27 | `payments` | → | `refunds` | 1:many | `refunds.payment_id` | RESTRICT | refund of a payment |
| 28 | `customers` | → | `customer_documents` | 1:many | `customer_documents.user_id` (→ customers) | CASCADE | customer docs |
| 29 | `users` | → | `owner_reviews` | 1:many | `owner_reviews.owner_id` | CASCADE | owner ratings |
| 30 | `users` | → | `admin_activities` | 1:many | `admin_activities.admin_id` | CASCADE | audit trail |
| 31 | `users` | → | `*verified_by*` | 1:many | `vehicle_documents.verified_by`, `customer_documents.verified_by` | SET NULL | who verified |
| 32 | `users` | → | `blocked_dates.created_by` | 1:many | `blocked_dates.created_by` | SET NULL | who blocked |

## Notes

- **RESTRICT** on `vehicles.owner_id`, `vehicles.model_id`,
  `bookings.vehicle_id`, `bookings.customer_id`, `payments.booking_id`, and
  `refunds.payment_id`: these rows are referenced by money/rental data, so the
  backend must delete through the correct path (cancel → complete → then
  delete) — the DB will not silently orphan a payment.
- **`vehicle_reviews` is optional on `booking_id`** (a customer can review
  without a completed booking link) but has a `UNIQUE (booking_id,
  customer_id)` so a given customer can post at most one review per booking.
- **Two ways to read "who owns a vehicle":** `vehicles.owner_id → users` is the
  authoritative link; the `owners` 1:1 table just carries owner-only fields
  (business name, verification). Keep them consistent in the backend.

## Derived (computed, not stored) relationships

| View / Function | Built from | Used for |
|---|---|---|
| `vehicle_ratings` | `vehicles` + `vehicle_reviews` | star rating & count on cards |
| `owner_ratings` | `owners` + `owner_reviews` | owner trust score |
| `vehicle_availability` | `bookings` (confirmed/active) + `blocked_dates` | free/busy calendar |
| `is_vehicle_available()` | `vehicle_availability` | booking-time guard |
