# Entity Relationship Diagram (Mermaid)

This diagram matches `schema/schema.sql` exactly. Render with any Mermaid
viewer (VS Code's "Markdown Preview Mermaid Support", or https://mermaid.live).

**Legend**
- `||--o{`  one-to-many
- `||--||`  one-to-one
- `}o--o{`  many-to-many (through a join table)
- `PK` primary key, `FK` foreign key

## 1. Users, roles & permissions

```mermaid
erDiagram
    users ||--o{ customers   : "1:1"
    users ||--o{ owners      : "1:1"
    users ||--o{ admins      : "1:1"
    users }o--o{ roles       : "via user_roles"
    roles }o--o{ permissions : "via role_permissions"
    users ||--o{ personal_access_tokens : "1:many"

    users {
        uuid id PK
        string name
        string email "unique"
        string phone
        string password "nullable - SSO/OAuth"
        string status "active|suspended|deleted"
    }
    customer_documents {
        uuid id PK
        uuid user_id FK "-> customers.user_id"
        string doc_type
        string file_ref
        string status
        date expires_at
    }
    roles {
        uuid id PK
        string slug "customer|owner|admin"
    }
    permissions {
        uuid id PK
        string slug
    }
    user_roles {
        uuid user_id PK,FK
        uuid role_id PK,FK
    }
    role_permissions {
        uuid role_id PK,FK
        uuid permission_id PK,FK
    }
    personal_access_tokens {
        bigint id PK
        uuid tokenable_id FK "-> users.id"
        string token "unique"
    }
```

## 2. Locations

```mermaid
erDiagram
    locations ||--o{ addresses : "1:many"
    locations ||--o{ vehicles  : "1:many"

    locations {
        uuid id PK
        string name
        char country
        double precision latitude
        double precision longitude
    }
    addresses {
        uuid id PK
        uuid location_id FK
        string label
        string line1
        char pincode
        double precision latitude
        double precision longitude
    }
```

## 3. Vehicles (taxonomy + the entity)

```mermaid
erDiagram
    vehicle_categories ||--o{ vehicle_models     : "1:many"
    vehicle_categories ||--o{ vehicle_body_types  : "1:many"
    vehicle_brands       ||--o{ vehicle_models     : "1:many"
    vehicle_models       ||--o{ vehicles           : "1:many"
    vehicle_body_types   ||--o{ vehicles           : "1:many"
    users                ||--o{ vehicles           : "owner 1:many"
    users                ||--o{ owners             : "1:1"
    vehicles             ||--o{ vehicle_images      : "1:many"
    vehicles             ||--o{ vehicle_documents   : "1:many"

    vehicle_models {
        uuid id PK
        uuid brand_id FK
        uuid category_id FK
        string name
        string slug "unique"
    }
    vehicle_body_types {
        uuid id PK
        uuid category_id FK
        string name
        string slug "unique"
    }
    vehicles {
        uuid id PK
        uuid owner_id FK "-> users"
        uuid model_id FK
        uuid body_type_id FK "nullable"
        uuid location_id FK "nullable"
        string title
        numeric base_price_per_day
        string fuel
        string transmission
        smallint seats
        jsonb features
        string operational_status "available|rented|maintenance"
        string approval_status "pending|approved|rejected"
    }
    vehicle_images {
        uuid id PK
        uuid vehicle_id FK
        string path
        boolean is_primary
    }
    vehicle_documents {
        uuid id PK
        uuid vehicle_id FK
        string doc_type "RC|Insurance|..."
        string file_ref "storage path"
        string status
        date expires_at
        uuid verified_by FK "-> users (admin)"
    }
```

## 4. Bookings, availability, payments, reviews

```mermaid
erDiagram
    vehicles      ||--o{ bookings : "1:many"
    users         ||--o{ bookings : "customer 1:many"
    addresses     ||--o{ bookings : "pickup/drop"
    bookings      ||--o{ payments : "1:many"
    bookings      ||--o{ booking_status_log : "1:many"
    bookings      ||--o{ booking_extensions : "1:many"
    bookings      ||--o{ refunds : "1:many"
    bookings      |o--o{ vehicle_reviews : "0..1:many"
    users         ||--o{ vehicle_reviews : "reviewer"
    users         ||--o{ owner_reviews : "reviewer + owner"
    users         ||--o{ owner_reviews : "owner 1:many"

    bookings {
        uuid id PK
        uuid vehicle_id FK
        uuid customer_id FK
        uuid pickup_address_id FK "nullable"
        uuid drop_address_id FK "nullable"
        timestamptz starts_at
        timestamptz ends_at
        int rental_days
        numeric base_amount
        numeric tax_amount
        numeric delivery_amount
        numeric total_amount
        string status "pending|confirmed|active|completed|cancelled"
        timestamptz cancelled_at
        string cancellation_reason
        numeric refund_amount
    }
    payments {
        uuid id PK
        uuid booking_id FK
        numeric amount
        string method
        string status
        string razorpay_payment_id "unique"
        string razorpay_order_id "unique"
    }
    payment_transactions {
        uuid id PK
        uuid payment_id FK
        string txn_ref "unique"
        string txn_type "charge|refund"
        string status
    }
    refunds {
        uuid id PK
        uuid payment_id FK
        uuid booking_id FK
        numeric amount
        numeric cancellation_charge
        string status
    }
    vehicle_reviews {
        uuid id PK
        uuid vehicle_id FK
        uuid customer_id FK
        uuid booking_id FK "nullable"
        smallint rating "1-5"
        string title
        text body
    }
    owner_reviews {
        uuid id PK
        uuid owner_id FK
        uuid customer_id FK
        smallint rating "1-5"
    }
```

## 5. Availability + admin audit

```mermaid
erDiagram
    vehicles      ||--o{ blocked_dates : "1:many"
    users         ||--o{ blocked_dates : "created by"
    users         ||--o{ admin_activities : "1:many"

    blocked_dates {
        uuid id PK
        uuid vehicle_id FK
        date from_date
        date to_date
        string reason
        uuid created_by FK
    }
    admin_activities {
        uuid id PK
        uuid admin_id FK
        string action
        string target_type
        uuid target_id
        jsonb metadata
    }
```

## Availability model (no single table — by design)

A vehicle's free/busy calendar is the **union** of:

1. Every booking in `confirmed` / `active` status  →  `bookings`
2. Every explicit block (maintenance, owner travel)   →  `blocked_dates`

Both are surfaced through the `vehicle_availability` view and checked by the
`prevent_booking_overlap` trigger, so two holding bookings can never overlap.
Cancelled bookings free the window automatically because the trigger only
counts `confirmed` + `active` rows.

```mermaid
flowchart LR
    B[bookings<br/>status = confirmed|active] --> U[vehicle_availability<br/>VIEW]
    K[blocked_dates] --> U
    U --> T[prevent_booking_overlap<br/>TRIGGER]
    U --> F[is_vehicle_available()<br/>function]
```
