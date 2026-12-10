# The Hub Coworking data model and design decisions

## 1. Purpose of this document

This document contains the data model required by the lab. It includes the conceptual ERD, the logical ERD, the ambiguity log, and the design rationale.

The model is based on the full brief, the business questions, and the supplied CSV structure.

The main business needs are:

- Members book rooms and desks by the hour.
- The database must prevent two bookings for the same resource and hour.
- The database must answer usage and revenue questions.
- The database must show which plan applied to a member on a particular date.
- Old invoices must remain explainable after a member changes plan or prices change.
- Staff must know who changed a booking or price and when.
- The model must support a future virtual-office membership.
- Free-form member and company notes need a clear storage decision.

## 2. Main modelling decision

Rooms and desks are both bookable resources. The brief does not say that a room contains desks or that desks belong to rooms. Therefore, this model does not create a room-to-desk relationship.

Both are stored in `resource`:

```text
resource_type = ROOM or DESK
```

A booking refers to one resource. This gives one booking rule for both rooms and desks:

Each active booking reserves one resource for one hour. The database must prevent another active booking for that same resource and hour. A cancelled booking remains in the history but does not prevent the hour from being booked again. The exact PostgreSQL constraint or index definition will be specified in the SQL scripts.

This is simpler than having separate room-booking and desk-booking tables.

## 3. Conceptual ERD

The conceptual ERD shows the business concepts and their relationships. It does not show every database column.

```mermaid
erDiagram
    COMPANY ||--o{ MEMBER : has
    COMPANY ||--o{ COMPANY_NOTE : has
    MEMBER ||--o{ MEMBER_NOTE : has
    MEMBER ||--o{ MEMBER_PLAN_HISTORY : has
    PLAN ||--o{ PLAN_VERSION : has
    PLAN_VERSION ||--o{ MEMBER_PLAN_HISTORY : assigned_to
    PLAN_VERSION ||--o{ PLAN_PRICE_HISTORY : has
    PLAN_VERSION ||--o{ PLAN_ENTITLEMENT : provides

    MEMBER ||--o{ BOOKING : makes
    RESOURCE ||--o{ BOOKING : is_booked_in
    BOOKING ||--o{ BOOKING_HISTORY : has

    MEMBER ||--o{ INVOICE : receives
    COMPANY o|--o{ INVOICE : may_be_billed
    INVOICE ||--o{ INVOICE_LINE : contains
    BOOKING o|--o{ INVOICE_LINE : may_be_charged_on
```

### Conceptual entity meanings

- **Company** stores an organisation connected to members. Its free-form notes are stored in `company_note`. A company may also be the invoice recipient.
- **Member** stores the person who books resources and receives invoices.
- **Plan** stores the stable identity of a membership plan.
- **Plan version** stores a version of the plan package. It can change the plan definition without changing the plan identity.
- **Member plan history** stores the plan version that applied to a member during a date range.
- **Plan price history** stores price periods for one plan version.
- **Plan entitlement** stores what a plan version provides, including future virtual-office features.
- **Resource** stores a bookable room or desk.
- **Booking** stores one resource booked for one whole hour.
- **Booking history** records changes to bookings and the actor and time of each change.
- **Invoice** stores a monthly bill for one member, an optional company bill-to recipient, and its issue-time plan and price snapshot.
- **Invoice line** stores the individual charge components of an invoice.

## 4. Logical ERD

The logical ERD adds keys, important attributes, and the main relationships.

```mermaid
erDiagram
    COMPANY {
        bigint company_id PK
        text company_name UK
        timestamptz created_at
    }

    MEMBER {
        bigint member_id PK
        bigint company_id FK
        text full_name
        text email UK
        boolean active
        timestamptz created_at
    }

    PLAN {
        bigint plan_id PK
        text plan_name UK
        text plan_type
        boolean active
    }

    PLAN_VERSION {
        bigint plan_version_id PK
        bigint plan_id FK
        text version_name
        date valid_from
        date valid_to
        boolean active
    }

    MEMBER_PLAN_HISTORY {
        bigint member_plan_history_id PK
        bigint member_id FK
        bigint plan_version_id FK
        date valid_from
        date valid_to
        text changed_by
        timestamptz changed_at
    }

    PLAN_PRICE_HISTORY {
        bigint plan_price_history_id PK
        bigint plan_version_id FK
        date valid_from
        date valid_to
        numeric monthly_fee_ghs
        integer included_room_hours
        numeric extra_room_hour_ghs
        text changed_by
        timestamptz changed_at
    }

    PLAN_ENTITLEMENT {
        bigint plan_entitlement_id PK
        bigint plan_version_id FK
        text entitlement_code
        numeric quantity
        text value_text
    }

    RESOURCE {
        bigint resource_id PK
        text resource_name UK
        text resource_type
        text status
        timestamptz created_at
    }

    BOOKING {
        bigint booking_id PK
        bigint member_id FK
        bigint resource_id FK
        timestamptz hour_starting
        text status
        text created_by
        timestamptz created_at
        text updated_by
        timestamptz updated_at
    }

    BOOKING_HISTORY {
        bigint booking_history_id PK
        bigint booking_id FK
        text action
        jsonb old_values
        jsonb new_values
        text changed_by
        timestamptz changed_at
    }

    INVOICE {
        bigint invoice_id PK
        text invoice_no UK
        bigint member_id FK
        bigint bill_to_company_id FK
        date billing_month
        bigint plan_version_id_at_issue FK
        text plan_name_at_issue
        text plan_type_at_issue
        numeric monthly_fee_at_issue
        integer included_room_hours_at_issue
        numeric extra_room_hour_ghs_at_issue
        numeric total_amount_ghs
        text status
        timestamptz issued_at
    }

    INVOICE_LINE {
        bigint invoice_line_id PK
        bigint invoice_id FK
        bigint booking_id FK
        text line_type
        text description
        numeric quantity
        numeric unit_price_ghs
        numeric line_amount_ghs
    }

    COMPANY_NOTE {
        bigint company_note_id PK
        bigint company_id FK
        text note_body
        text note_type
        text created_by
        timestamptz created_at
    }

    MEMBER_NOTE {
        bigint member_note_id PK
        bigint member_id FK
        text note_body
        text note_type
        text created_by
        timestamptz created_at
    }

    COMPANY ||--o{ MEMBER : has
    COMPANY ||--o{ COMPANY_NOTE : has
    MEMBER ||--o{ MEMBER_NOTE : has
    MEMBER ||--o{ MEMBER_PLAN_HISTORY : has
    PLAN ||--o{ PLAN_VERSION : has
    PLAN_VERSION ||--o{ MEMBER_PLAN_HISTORY : used_in
    PLAN_VERSION ||--o{ PLAN_PRICE_HISTORY : has
    PLAN_VERSION ||--o{ PLAN_ENTITLEMENT : provides
    MEMBER ||--o{ BOOKING : makes
    RESOURCE ||--o{ BOOKING : receives
    BOOKING ||--o{ BOOKING_HISTORY : changes
    MEMBER ||--o{ INVOICE : receives
    COMPANY o|--o{ INVOICE : may_be_billed
    INVOICE ||--o{ INVOICE_LINE : contains
    BOOKING o|--o{ INVOICE_LINE : may_reference
    MEMBER ||--o{ MEMBER_NOTE : has
```

## 5. Relationship and cardinality explanation

1. One company can have zero or many members. A member belongs to zero or one company because a freelancer may not have a company.
2. One company can have zero or many company notes. Each company note belongs to exactly one company.
3. One member can have zero or many plan-history rows. Each history row belongs to exactly one member.
4. One plan can have zero or many plan versions. Each plan version belongs to exactly one plan.
5. One plan version can appear in zero or many member-history rows. Each history row refers to exactly one plan version.
6. One plan version can have zero or many price-history rows. Each price-history row belongs to exactly one plan version.
7. One plan version can provide zero or many entitlements. Each entitlement belongs to exactly one plan version.
8. One member can create zero or many bookings. Each booking is created by exactly one member.
9. One resource can have zero or many bookings over time. Each booking refers to exactly one resource.
10. One booking can have zero or many history records. Each history record refers to exactly one booking.
11. One member can receive zero or many invoices. Each invoice belongs to exactly one member.
12. One invoice contains one or many invoice lines. Each invoice line belongs to exactly one invoice.
13. An invoice line may reference zero or one booking. A booking may be referenced by zero or many lines, although the normal case is one booking linked to one charge line.
14. One member can have zero or many notes. Each member note belongs to exactly one member.
15. A company can be the bill-to recipient for zero or many invoices. An invoice has zero or one company bill-to recipient.
16. Every invoice still belongs to exactly one member for the required per-member revenue question.

`company_note` is a separate table. This supports multiple notes, note types, and note history without overwriting the previous note. `bill_to_company_id` is separate from `member_id` because the member who books may not be the party receiving the invoice.

## 6. Important constraints

### Booking uniqueness

The database must prevent two active bookings for the same resource and hour. A cancelled booking remains in the history but does not reserve the time slot.

The supplied CSV already contains a double-booked room: Room A at 2025-02-20 11:00 for Nii Armah and Zainab Musah. The import will load the raw rows into staging, report the conflict, and quarantine both rows until the business confirms which booking is valid. Do not silently choose a winner. Only resolved rows enter `booking`. The SQL scripts will enforce the uniqueness rule for the resolved rows.

### Date-range history

A member should have no overlapping active plan-history periods. A plan version should also have no overlapping price-history periods. The final PostgreSQL schema should enforce or validate this rule.

Use half-open date periods: `valid_from` is inclusive and `valid_to` is exclusive. A null `valid_to` means no end date has been recorded; the period is current as of the export snapshot. Queries must use `valid_from <= requested_date AND (valid_to IS NULL OR requested_date < valid_to)`.

### Hourly bookings

`hour_starting` represents one whole hour because the CSV has one row per booked hour. The schema should reject timestamps that do not start on the hour.

### Resource types

`resource_type` is restricted to `ROOM` and `DESK`. `plan_type` is restricted to `PHYSICAL` and `VIRTUAL`.

## 7. Why these tables are needed

### Company, member, and notes

The bookings CSV repeats member name, company, email, and notes on every row. Keeping these values in `booking` would create update anomalies and duplicated data. Moving them to their own tables supports third normal form.

The member note and company note tables store notes separately from the main identity rows. This avoids putting multiple notes into one column and allows notes to have a type, author, and timestamp.

### Plan, plan_version, and member_plan_history

The `current_plan` field in the bookings export records the plan shown as current at the time of export; it does not establish a member's plan on earlier dates. `plan` is the stable plan identity, while `plan_version` identifies the version of the package assigned at the time. `member_plan_history` allows a query such as:

```text
Which plan was Bright Asare on 2025-01-10?
```

The row whose half-open date range contains the requested date identifies the plan. The reporting window is 2025-01-01 through 2025-02-28; 2025-01-01 is the start of modeled coverage, not the member's actual start date. At the start of the window, use the `new_plan` from the latest change before 2025-01-01. If there is no earlier change but a change occurs during the window, use that row's `old_plan` at the start of the window. If no changes are recorded, use `current_plan` from the bookings export and assume it remained unchanged during the window. For each change during the window, the old plan applies before `changed_on`, and the new plan applies from that date. These rules assume that `plan_changes` contains every change during the window. The model does not claim plan history before 2025-01-01 unless the source data supports it.

### Plan_price_history

The plan CSV gives the current plan prices, but prices can change. `plan_price_history` records the monthly fee, included room hours, and extra room-hour price that applied during each period for one `plan_version`. This is separate from `plan_version`: a package version describes the plan definition, while price history records the amounts that applied over time. It also records who changed the price and when.

This makes old billing calculations explainable without changing the current plan record.

### Plan_entitlement

The supplied `plans.csv` records plan prices and included room hours, but not virtual-office entitlements. The brief says the business plans to introduce a virtual-office membership with a business address and mail handling but no physical desk.

`plan_entitlement`, linked to `plan_version`, can represent those features without adding a new table for virtual members or adding many nullable columns to `member`:

```text
BUSINESS_ADDRESS
MAIL_HANDLING
ROOM_HOURS
DESK_ACCESS
```

`plan_type` on `plan` gives a direct classification of `PHYSICAL` or `VIRTUAL`. The entitlements describe what that type actually provides. A virtual plan can therefore have address and mail entitlements and no desk-access entitlement.

This is the reason to retain `plan_entitlement`. It is connected to a stated future change, rather than being a cosmetic abstraction.

### Invoice and invoice_line

`invoice` is required by the invoices CSV and the revenue questions. `bill_to_company_id` is nullable because the CSV identifies the member but does not provide a separate bill-to field. The invoice `*_at_issue` columns preserve the historical plan and price values. `invoice_line` is recommended because the brief requires reconstruction of an invoice and explanation of why one month differs from another.

For example, an invoice could contain:

```text
monthly plan fee     300
extra room hours     2 x 60
credit               -20
```

The invoice line records the calculation components instead of storing only an unexplained total.

### Invoice plan values at issue time

The invoice `*_at_issue` columns preserve the plan name, type, allowance, and prices used when the invoice was raised.

The brief requires this because an old invoice must remain explainable after a member changes plan or a plan price changes. The current plan data remains normalized in `plan`, `plan_version`, and `plan_price_history`, while the invoice stores the facts used for a past financial record.

This is intentional historical denormalization. The snapshot values belong directly on the invoice because they describe the calculation used to produce that invoice.

### Company billing

The required revenue question remains member-based through `invoice.member_id`. The bookings export includes a member note requesting company billing, but the invoices export has no separate bill-to field. Therefore, `invoice.bill_to_company_id` is optional and should be populated only when the recipient is confirmed.

### Booking_history

The brief says that when a booking changes, the manager wants to know who changed it and when. `booking_history` records the action, old values, new values, actor, and time.

The current state belongs in `booking`. The history belongs in `booking_history`. This avoids losing the old resource or hour when a booking is moved or cancelled.

## 8. Design rationale

### Normalization

The raw booking export is not in third normal form because it repeats member details, company details, notes, and the current plan on every booking row. The proposed model separates these facts into tables and uses foreign keys from bookings and invoices.

Resource details are stored once in `resource`. Member details are stored once in `member`. Plan identity, plan versions, prices, entitlements, and member plan periods are stored separately because they change at different rates.

The invoice snapshot and invoice lines are deliberate exceptions for historical accounting. An invoice must preserve what was used at the time it was issued. Recalculating an old invoice only from today's plan table would make historical evidence unreliable.

### History and audit

The model has two kinds of history:

- Business history: `member_plan_history` and `plan_price_history` answer what plan version or price applied during a period.
- Change audit: `booking_history` records who changed a booking and when.

The invoice stores the issue-time pricing values because an invoice is a financial record and must remain explainable.

### Future virtual-office membership

The future change is handled by `plan_type` and `plan_entitlement`. A virtual plan can be added as another row in `plan` with virtual-office entitlements. Existing members, resources, bookings, and invoices do not need new tables.

The model does not assume that every member must have a desk or room. A virtual-office member can have no physical resource booking and still have a valid membership and invoice.

### Free-form notes: relational database or document store

The notes should remain in PostgreSQL for this lab. The notes are connected to members and companies, and keeping them in the same database makes ownership, access, backup, and transactions simpler.

Member notes use a child table because a member can have multiple notes over time. Company notes use their own table because the requirement refers to free-form notes and the business may need more than one note over time.

A document store would be reasonable if notes became an independent feature with deeply nested structures, separate permissions, versioning, or specialised full-text search. Those requirements are not in the brief, so a document store would add unnecessary infrastructure.

## 9. Business-question mapping

| Question | Main tables | Calculation or rule |
|---|---|---|
| Room utilization | `resource`, `booking` | Generate weekday hours from 09:00 to 17:00 and left join active room bookings so unused rooms remain. |
| Revenue per member | `member`, `invoice` | Sum invoice totals by member and billing month. |
| Members below allowance | `member`, `booking`, `resource`, `member_plan_history`, `plan_price_history` | Count February room hours and compare with the price period active for the member. |
| Reconstruct Zainab’s invoice | `invoice`, `invoice_line`, `plan_version` | Read issue-time snapshot columns and charge lines; do not use current prices. |
| Plan on a date | `member_plan_history`, `plan_version`, `plan` | Select the history row whose half-open period contains the requested date. |

## 10. Ambiguity log

| Unclear point | Decision | Reason and result |
|---|---|---|
| Do rooms contain desks? | No relationship in the first model. | The brief only says that both can be booked. A shared resource table is simpler. |
| Are rooms and desks different booking processes? | No. Both use `booking`. | Both are booked by one whole hour and follow the same double-booking rule. |
| Is the plan name an enum? | Store plan names in `plan.plan_name` with a unique constraint. | New plans can be added as data without changing the database type. |
| Does every member belong to a company? | No. `member.company_id` is nullable. | Freelancers are shown in the sample data. |
| Where should company notes be stored? | Use a separate `company_note` table. | The brief mentions company notes, and a child table supports multiple notes and history without overwriting data. |
| Can members have many notes? | Yes. Use `member_note`. | Notes can be added without overwriting older notes. |
| What does `current_plan` in bookings mean? | Treat it as the plan recorded as current at the export snapshot, not as historical truth. | It does not establish which plan applied on earlier dates; use `plan_changes` for dated history. |
| What does `changed_on` mean in plan changes? | It is the effective date of the new plan. | The old period ends at this date, and the new period starts at this date. |
| What are the plan-period boundaries? | Use half-open periods: inclusive `valid_from`, exclusive `valid_to`. | A change on 2025-02-01 cannot overlap the previous period. |
| How is each member’s starting plan for the reporting window determined? | Use the `new_plan` from the latest change before 2025-01-01. If there is no earlier change but a change occurs during the window, use that row’s `old_plan` at the start of the window. If no changes are recorded, use `current_plan` from the bookings export and assume it remained unchanged during the window. | This assumes `plan_changes` contains every change during the window. The exports do not establish actual membership start dates or earlier plan history. |
| How is the known double booking handled? | Quarantine both conflicting source rows until investigated. | No source row is silently discarded and no invalid duplicate enters the final table. |
| Can a company be billed instead of a member? | Add nullable `invoice.bill_to_company_id`; keep `invoice.member_id` required. | Member revenue remains queryable and company billing is represented when confirmed. |
| Can plan prices change while the plan name stays the same? | Yes. Add a new `plan_price_history` period. | Old prices remain available for old invoices. |
| Why preserve plan values on invoices? | Store `*_at_issue` snapshot columns on `invoice`. | Old invoices remain explainable after later plan changes while keeping the schema simple. |
| Is an invoice made of multiple charges? | Assume yes and keep `invoice_line`. | This explains monthly fees, extra hours, credits, and differences. |
| Do desk hours count against included room hours? | No. The allowance is specifically named room hours. | A separate desk entitlement can be added if the business defines one. |
| Is there one invoice per member per month? | Assume yes for the lab. | Add a unique constraint on member and billing month. |
| Are all rooms available on weekdays from 09:00 to 17:00? | Assume yes for the current queries. | This is the availability rule given in the business questions. |
| Can bookings start outside 09:00–17:00? | Assume bookings start between 09:00 and 16:00 so each one-hour booking ends by 17:00. | The supplied bookings contain no starts before 09:00 or at or after 17:00. The business questions define this window for room availability but do not state a booking-time restriction. |
| Should cancelled bookings block reuse of the hour? | Treat cancelled bookings as no longer active. | Use a partial unique index if cancelled history is retained. |
| What booking changes need audit? | Record creation, movement, cancellation, and status changes. | These are the changes most likely to matter in disputes. |





