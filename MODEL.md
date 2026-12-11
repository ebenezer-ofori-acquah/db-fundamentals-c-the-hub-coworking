MODEL.md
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

Each active booking reserves one resource for one hour. The database prevents another active booking for that same resource and hour. A cancelled booking remains in the history but does not prevent the hour from being booked again. `sql/schema.sql` enforces this with a partial unique index.

This is simpler than having separate room-booking and desk-booking tables.

## 3. Conceptual ERD

The conceptual ERD shows the business concepts and their relationships. It does not show every database column.

```mermaid
erDiagram
    COMPANY o|--o{ MEMBER : has
    COMPANY ||--o{ COMPANY_NOTE : has
    MEMBER ||--o{ MEMBER_NOTE : has
    MEMBER ||--o{ MEMBER_PLAN_HISTORY : has
    PLAN ||--o{ PLAN_VERSION : has
    PLAN_VERSION ||--o{ MEMBER_PLAN_HISTORY : assigned_to
    PLAN_VERSION ||--o{ PLAN_PRICE_HISTORY : has
    PLAN_PRICE_HISTORY ||--o{ PLAN_PRICE_HISTORY_AUDIT : changes_logged
    PLAN_VERSION ||--o{ PLAN_ENTITLEMENT : provides

    MEMBER ||--o{ BOOKING : makes
    RESOURCE ||--o{ BOOKING : is_booked_in
    BOOKING ||--o{ BOOKING_HISTORY : has

    MEMBER o|--o{ INVOICE : receives
    COMPANY o|--o{ INVOICE : may_be_billed
    PLAN_PRICE_HISTORY o|--o{ INVOICE : selected_at_month_end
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
- **Plan price history audit** records who changed a price-history row and when.
- **Plan entitlement** stores what a plan version provides, including future virtual-office features.
- **Resource** stores a bookable room or desk.
- **Booking** stores one resource booked for one whole hour.
- **Booking history** records changes to bookings and the actor and time of each change.
- **Invoice** stores a monthly bill, its source email, an optional member and company recipient, and the plan price matched to its billing month.
- **Invoice line** stores the individual charge components of an invoice.

## 4. Logical ERD

The logical ERD adds keys, important attributes, and the main relationships. In the schema, `member.email` is unique case-insensitively.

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
        timestamptz created_at
    }

    PLAN {
        bigint plan_id PK
        text plan_name UK
        plan_type plan_type
    }

    PLAN_VERSION {
        bigint plan_version_id PK
        bigint plan_id FK
        text version_name
        date valid_from
        date valid_to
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
    }

    PLAN_PRICE_HISTORY_AUDIT {
        bigint plan_price_history_audit_id PK
        bigint plan_price_history_id FK
        text action
        jsonb old_values
        jsonb new_values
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
        resource_type resource_type
        timestamptz created_at
    }

    BOOKING {
        bigint booking_id PK
        bigint member_id FK
        bigint resource_id FK
        timestamp hour_starting
        booking_status status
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
        bigint member_id FK NULL
        text member_email
        bigint bill_to_company_id FK
        date billing_month
        bigint plan_price_history_id_for_month FK NULL
        numeric total_amount_ghs
        invoice_status status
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

    COMPANY o|--o{ MEMBER : has
    COMPANY ||--o{ COMPANY_NOTE : has
    MEMBER ||--o{ MEMBER_NOTE : has
    MEMBER ||--o{ MEMBER_PLAN_HISTORY : has
    PLAN ||--o{ PLAN_VERSION : has
    PLAN_VERSION ||--o{ MEMBER_PLAN_HISTORY : used_in
    PLAN_VERSION ||--o{ PLAN_PRICE_HISTORY : has
    PLAN_PRICE_HISTORY ||--o{ PLAN_PRICE_HISTORY_AUDIT : logs_changes
    PLAN_VERSION ||--o{ PLAN_ENTITLEMENT : provides
    MEMBER ||--o{ BOOKING : makes
    RESOURCE ||--o{ BOOKING : receives
    BOOKING ||--o{ BOOKING_HISTORY : changes
    MEMBER o|--o{ INVOICE : receives
    COMPANY o|--o{ INVOICE : may_be_billed
    PLAN_PRICE_HISTORY o|--o{ INVOICE : selected_at_month_end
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
11. One member can receive zero or many invoices. An invoice can link to one member profile; an unmatched source invoice retains its email with no member link.
12. A draft invoice may have no lines while it is being prepared; every non-draft invoice has one or more lines. Each invoice line belongs to exactly one invoice.
13. An invoice line may reference zero or one booking, and any referenced booking must belong to the invoice member. A booking may be referenced by zero or many lines, although the normal case is one booking linked to one charge line.
14. One member can have zero or many notes. Each member note belongs to exactly one member.
15. A company can be the bill-to recipient for zero or many invoices. An invoice has zero or one company bill-to recipient.
16. One price-history row can have zero or many audit records. Each audit record refers to exactly one price-history row.
17. One price-history row can be referenced by zero or many invoices. A matched invoice references the price row for the member's month-end plan; unmatched invoices have no price-history reference.

The source email is retained on every invoice, including invoices without a matching member profile, which keeps all invoice totals available to the revenue question. `company_note` is a separate table so a company can have multiple typed notes. `bill_to_company_id` is separate from `member_id` because the member who books may not be the party receiving the invoice.

## 6. Important constraints

### Booking uniqueness

The database must prevent two active bookings for the same resource and hour. A cancelled booking remains in the history but does not reserve the time slot.

The supplied CSV already contains a double-booked room: Room A at 2025-02-20 11:00 for Nii Armah and Zainab Musah. The staging loader retains both raw rows and reports the conflict. Do not silently choose a winner; only resolved rows should enter `booking`. The schema enforces uniqueness for active bookings.

### Date-range history

A member should have no overlapping plan-history periods. A plan version should also have no overlapping price-history periods. `sql/schema.sql` enforces both rules with exclusion constraints.

Use half-open date periods: `valid_from` is inclusive and `valid_to` is exclusive. A null `valid_to` means no end date has been recorded; the period is current as of the export snapshot. Queries must use `valid_from <= requested_date AND (valid_to IS NULL OR requested_date < valid_to)`.

### Hourly bookings

`hour_starting` represents one whole hour because the CSV has one row per booked hour. The schema should reject timestamps that do not start on the hour.

### Resource types

`resource_type` is restricted to `ROOM` and `DESK`. `plan_type` is restricted to `PHYSICAL` and `VIRTUAL`.

## 7. Why these tables are needed

### Company, member, and notes

The bookings CSV repeats member name, company, email, and notes on every row. Keeping these values in `booking` would create update anomalies and duplicated data. Moving them to their own tables supports third normal form.

The member note and company note tables store notes separately from the main identity rows. This avoids putting multiple notes into one column and allows each note to have a type, author, and timestamp.

### Plan, plan_version, and member_plan_history

The `current_plan` field in the bookings export records the plan shown as current at the time of export; it does not establish a member's plan on earlier dates. `plan` is the stable plan identity, while `plan_version` identifies the version of the package assigned at the time. `member_plan_history` allows a query such as:

```text
Which plan was Bright Asare on 2025-01-10?
```

The row whose half-open date range contains the requested date identifies the plan. History rows cannot be deleted or have their member, plan, or start date changed; an open period can only be closed once. The reporting window is 2025-01-01 through 2025-02-28; 2025-01-01 is the start of modeled coverage, not the member's actual start date. At the start of the window, use the `new_plan` from the latest change before 2025-01-01. If there is no earlier change and the first in-window change is after 2025-01-01, use that row's `old_plan` at the start of the window. A change effective on 2025-01-01 applies from that date. If no changes are recorded, use `current_plan` from the bookings export and assume it remained unchanged during the window. For each change during the window, the old plan applies before `changed_on`, and the new plan applies from that date. These rules assume that `plan_changes` contains every change during the window. The model does not claim plan history before 2025-01-01 unless the source data supports it.

### Plan_price_history

The plan CSV gives the current plan prices, but prices can change. `plan_price_history` records the monthly fee, included room hours, and extra room-hour price that applied during each period for one `plan_version`. This is separate from `plan_version`: a package version describes the plan definition, while price history records the amounts that applied over time. `plan_price_history_audit` records who changed a price-history row and when.

This makes old billing calculations explainable without changing the current plan record.

### Plan_entitlement

The supplied `plans.csv` records plan prices and included room hours, but not plan types or virtual-office entitlements. The model treats the supplied plans as physical plans; the brief says the business plans to introduce a virtual-office membership with a business address and mail handling but no physical desk.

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

`invoice` and `invoice_line` are the normalized invoice tables. For a matched member, the invoice uses the full monthly fee of the plan active on the last day of the billing month. The seed checks that the source invoice total equals that fee and fails the transaction if it does not. Each invoice has one `MONTHLY_PLAN_FEE` line. The `invoice_monthly_details` view lists the plan names held during the month in effective-date order without storing a denormalized list on `invoice`.

Invoices without a matching member profile retain their source email and total, with no plan-price reference. `bill_to_company_id` is nullable because the source does not identify a separate bill-to recipient.

Draft invoices and their lines can be edited while being prepared. When an invoice is issued, its financial details and lines become immutable. An issued invoice can only change status to paid or void; it cannot be deleted. Every non-draft invoice has at least one line, and the sum of its rounded line amounts must equal its recorded total. Add the invoice and its lines, then issue it in the same transaction so the database can validate the complete invoice at commit.

The supplied invoices contain one monthly total, and each total matches the applicable plan fee. The seed therefore creates one `MONTHLY_PLAN_FEE` line per invoice. It does not derive additional charge lines from bookings.

### Invoice plan and price by billing month

`invoice.plan_price_history_id_for_month` references the price row for the member's plan active on the last day of the billing month. The invoice total must equal that row's monthly fee. For a mid-month change, `invoice_monthly_details.plans` lists every plan held during the month, while the amount uses the plan active at month-end.

The schema checks that the referenced price, plan version, and member-plan period are all active at month-end. It also rejects member-plan changes that would invalidate an issued invoice. Referenced prices cannot be changed or deleted; future prices use new history rows.

This keeps old invoices explainable without copying plan names onto every invoice. `invoice_line.unit_price_ghs` records the selected monthly fee, and the schema requires the invoice total to equal both that fee and the sum of its line amounts.

### Company billing

The revenue question aggregates issued and paid rows from `invoice`, then full-joins totals to member profiles by case-insensitive email. Members without invoices remain in the result with zero revenue, and invoices without a matching member remain visible through `invoice.member_email` and are reported separately. The bookings export includes a member note requesting company billing, but the invoices export has no separate bill-to field. Therefore, `invoice.bill_to_company_id` is optional and should be populated only when the recipient is confirmed.

### Booking_history

The brief says that when a booking or price changes, the manager wants to know who changed it and when. The audit tables record the action, old values, new values, actor, and time. The actor is PostgreSQL's authenticated `session_user`, not a caller-settable session variable. Staff need individual database logins for individual attribution; a shared login such as `postgres` can identify only that shared account.

The current state belongs in `booking`. The history belongs in `booking_history`. This avoids losing the old resource or hour when a booking is moved or cancelled.

## 8. Design rationale

### Normalization

The raw booking export is not in third normal form because it repeats member details, company details, notes, and the current plan on every booking row. The proposed model separates these facts into tables and uses foreign keys from bookings and invoices.

Resource details are stored once in `resource`. Member details are stored once in `member`. Plan identity, plan versions, prices, entitlements, and member plan periods are stored separately because they change at different rates.

Member email is the matching identifier for imported records. A unique index on `lower(email)` enforces case-insensitive uniqueness, so casing differences cannot create duplicate member profiles.

Invoices reference the plan-price row matched to the billing month rather than copying plan and price attributes. The referenced history is retained, and its price values cannot be changed after an invoice uses them. Issued invoices and their lines are immutable, and the invoice total must match the sum of the line amounts. Retaining `invoice.total_amount_ghs` preserves the amount supplied on the invoice while the schema enforces that it agrees with the line.

### History and audit

The model has two kinds of history:

- Business history: `member_plan_history` and `plan_price_history` answer what plan version or price applied during a period.
- Change audit: `booking_history` records who changed a booking and when. `plan_price_history_audit` records changes to price-history rows. Both record PostgreSQL's authenticated login identity.

The invoice points to the plan-price history row associated with its billing month, so later price changes do not replace the historical source.

### Improvement: monthly room-usage view

`member_monthly_room_usage` totals active room hours by member and month. Question 3 uses
it to compare February usage with plan allowances. This keeps the report query simple and
avoids repeating the booking aggregation.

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
| Room utilization | `resource`, `booking` | Generate weekday hours from 09:00 to 17:00 and left join room bookings so rooms with no bookings remain. |
| Revenue per member | `member`, `invoice` | Sum issued and paid invoice totals by member and billing month; include members with no invoices and retain unmatched invoice emails. |
| Members below allowance | `member`, `member_monthly_room_usage`, `member_plan_history`, `plan_price_history` | Compare February room hours from the view with the included hours on the plan and price period active on 2025-02-28; do not prorate plan changes. |
| Reconstruct Zainab’s invoice | `invoice_monthly_details`, `member_plan_history`, `plan_version`, `plan_price_history` | Show the plans held during each billing month and compare the invoice total with the full fee for the plan active at month-end. |
| Plan on a date | `member_plan_history`, `plan_version`, `plan` | Select the history row whose half-open period contains the requested date. |

## 10. Ambiguity log

| Unclear point | Decision | Reason and result |
|---|---|---|
| Do rooms contain desks? | No relationship in the first model. | The brief only says that both can be booked. A shared resource table is simpler. |
| Are rooms and desks different booking processes? | No. Both use `booking`. | Both are booked by one whole hour and follow the same double-booking rule. |
| Is the plan name an enum? | Store plan names in `plan.plan_name` with a unique constraint. | New plans can be added as data without changing the database type. |
| Does every member belong to a company? | No. `member.company_id` is nullable. | Freelancers are shown in the sample data. |
| Does the CSV value `Freelance` identify a company? | No; map it to a null company for the member. | It describes a member's working arrangement, not a company entity. |
| How should repeated member rows be reconciled? | Match members by case-insensitive email and do not replace known company or name values with blanks. | The export contains an uppercase email and a blank company for a member whose other rows provide those details. |
| Where should company notes be stored? | Use a separate `company_note` table. | The brief mentions company notes, and a child table supports multiple typed notes without putting them in one field. |
| Are company notes present in the supplied CSVs? | No; do not turn member booking notes into company notes without confirmation. | The export has no separate company-note field or ownership information. |
| Can members have many notes? | Yes. Use `member_note`. | Notes can be added without overwriting older notes. |
| How should repeated member notes in the booking export be loaded? | Store each distinct note once per member; do not treat repetitions on bookings as separate notes or infer when a note was written. | The export repeats the same note on multiple booking rows and supplies no note timestamp. An import timestamp must not be presented as the note's original creation time. |
| Who authored the exported notes? | Use an explicit source/import label if notes are loaded; do not claim the importer wrote the original note. | The booking export contains note text but no note author. |
| What does `current_plan` in bookings mean? | Treat it as the plan recorded as current at the export snapshot, not as historical truth. | It does not establish which plan applied on earlier dates; use `plan_changes` for dated history. |
| What does `changed_on` mean in plan changes? | It is the effective date of the new plan. | The old period ends at this date, and the new period starts at this date. |
| What are the plan-period boundaries? | Use half-open periods: inclusive `valid_from`, exclusive `valid_to`. | A change on 2025-02-01 cannot overlap the previous period. |
| How is each member’s starting plan for the reporting window determined? | Use the `new_plan` from the latest change before 2025-01-01. If there is no earlier change and the first in-window change is after 2025-01-01, use that row’s `old_plan` at the start. A change effective on 2025-01-01 applies from that date. If no changes are recorded, use `current_plan` from the bookings export and assume it remained unchanged during the window. | This assumes `plan_changes` contains every change during the window. The exports do not establish actual membership start dates or earlier plan history. |
| Who and when are recorded for a baseline plan-history row inferred from the export? | Use an explicit import/source label for `changed_by` and the row-recording time for `changed_at`; do not present either as the original membership-change actor or time. | The baseline assignment is inferred from exports and has no original actor or timestamp. |
| When did the prices in `plans.csv` take effect? | For the lab's reporting window, assume the supplied prices applied from 2025-01-01 through 2025-02-28 unless the business supplies dated price changes. | The CSV contains current prices but no effective dates; this is a bounded reporting assumption, not proven price history. |
| What type are the supplied plans? | Treat the supplied plans as physical plans; add a virtual plan when that offering is introduced. | The brief describes the existing offering as physical and the virtual office as a future addition; `plans.csv` does not include a type column. |
| How is the known double booking handled? | Keep both conflicting rows in raw staging until investigated; insert only the resolved booking in the final table. | No source row is silently discarded and no invalid duplicate enters the final table. |
| Can a company be billed instead of a member? | Add nullable `invoice.bill_to_company_id`; link `invoice.member_id` when the profile is known. | Member revenue remains queryable and company billing is represented when confirmed. |
| Does the booking note “Invoice to the company” prove the invoice recipient? | No; leave `bill_to_company_id` unset until the recipient is confirmed. | The note is not a structured invoice instruction and the invoice export has no bill-to field. |
| Can plan prices change while the plan name stays the same? | Yes. Add a new `plan_price_history` period. | Old prices remain available for old invoices. |
| How are invoice plan and price details preserved? | Reference the matching `plan_price_history` row on `invoice`; retrieve plan details through joins. | This avoids copying plan and price values while retaining the history associated with the billing month. |
| Can an invoice line charge another member's booking? | No; a referenced booking must belong to the invoice member. | The company bill-to recipient may differ, but the member remains the person whose booking is being charged. |
| Should the invoice total be stored as well as line amounts? | Keep the source total and require it to equal the sum of the lines when issued. | This is a deliberate stored-source-total exception; retaining it preserves the amount supplied on the invoice while the constraint prevents divergence. |
| How are source monthly invoice totals represented as lines? | Create one `MONTHLY_PLAN_FEE` line equal to the source total; retain `invoice_line` for charge components. | The source provides one monthly total per invoice, which matches the monthly fee in the plan data. |
| How are invoices handled when a plan changes during a billing month? | List every plan held during the month and charge the full monthly fee for the plan active on the last day. | The source records Bright's RESIDENT-to-STUDIO change on 2025-01-15 and a January total equal to the STUDIO fee. The brief gives no issue date or proration rule, so month-end is the selected billing rule. |
| What if a source invoice total differs from the month-end plan fee? | Reject the seed transaction and do not create a contradictory normalized invoice. | The source amount is checked against the selected plan price; the normalized invoice and its monthly-fee line use that price. |
| What if an invoice email has no member profile? | Keep the invoice, retain its source email, and leave `member_id` and the plan-price reference null. | This preserves the invoice without inventing a member profile or plan assignment. |
| When is an invoice editable? | A draft is editable while prepared; on issue, freeze its financial fields and lines. Allow only an issued invoice's status to move to paid or void. | This preserves a reconstructable issued invoice while allowing normal draft preparation and payment-status updates. |
| How is the audit actor identified? | Record PostgreSQL's authenticated `session_user`; use individual database logins when staff-level attribution is needed. | A caller-settable actor value is not authentication, and a shared login identifies only the shared account. |
| What does the first booking audit event mean for an imported booking? | It records when and by whom the row was first loaded into this database, not when the original booking was made. | The bookings export contains no original creation time or creator. |
| Do desk hours count against included room hours? | No. The allowance is specifically named room hours. | A separate desk entitlement can be added if the business defines one. |
| Is there one invoice per member per month? | Assume one invoice per source email and billing month. | Enforce unique member/billing-month pairs and unique email/billing-month pairs. |
| Are all listed rooms available on weekdays from 09:00 to 17:00? | Treat every room in the resource list as available during those hours for the reporting window. | The business question gives that schedule and the exports contain no room closure or downtime history. |
| Can bookings start outside 09:00–17:00? | Assume bookings start between 09:00 and 16:00 so each one-hour booking ends by 17:00. | The supplied bookings contain no starts before 09:00 or at or after 17:00. The business questions define this window for room availability but do not state a booking-time restriction. |
| How is plan allowance handled if a member changes plan during February? | Compare February usage against the included room hours on the plan active on 2025-02-28; do not prorate. | The brief provides no proration rule, so the query uses a consistent end-of-month comparison. |
| Should cancelled bookings block reuse of the hour? | Treat cancelled bookings as no longer active. | Use a partial unique index if cancelled history is retained. |
| What booking changes need audit? | Record creation, movement, cancellation, and status changes. | These are the changes most likely to matter in disputes. |
