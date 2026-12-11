/*
 Run once after schema.sql and load_csv_staging.sql, from the project root.
 This seeds verified rows into an empty normalized schema. Conflicting bookings
 are reported and skipped; monthly invoices are loaded from invoices.csv.
*/

\set ON_ERROR_STOP on

BEGIN;

CREATE TEMP TABLE seed_invoices_source (
    invoice_no   text,
    member_email text,
    month        text,
    amount_ghs   numeric(12,2),
    status       text
) ON COMMIT DROP;

\copy seed_invoices_source (invoice_no, member_email, month, amount_ghs, status) FROM 'data\invoices.csv' WITH (FORMAT csv, HEADER true, NULL '')

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM staging.bookings_raw)
       OR NOT EXISTS (SELECT 1 FROM staging.plans_raw) THEN
        RAISE EXCEPTION
            'Load bookings.csv and plans.csv into staging before running this seed';
    END IF;

    IF EXISTS (SELECT 1 FROM company)
       OR EXISTS (SELECT 1 FROM member)
       OR EXISTS (SELECT 1 FROM member_note)
       OR EXISTS (SELECT 1 FROM company_note)
       OR EXISTS (SELECT 1 FROM plan)
       OR EXISTS (SELECT 1 FROM plan_version)
       OR EXISTS (SELECT 1 FROM plan_price_history)
       OR EXISTS (SELECT 1 FROM member_plan_history)
       OR EXISTS (SELECT 1 FROM plan_entitlement)
       OR EXISTS (SELECT 1 FROM resource)
       OR EXISTS (SELECT 1 FROM booking)
       OR EXISTS (SELECT 1 FROM invoice)
       OR EXISTS (SELECT 1 FROM invoice_line) THEN
        RAISE EXCEPTION
            'Normalized tables are not empty; run this seed only once on a fresh schema';
    END IF;

    IF EXISTS (
        SELECT lower(btrim(member_email))
        FROM staging.bookings_raw
        GROUP BY lower(btrim(member_email))
        HAVING COUNT(DISTINCT NULLIF(btrim(member_name), '')) > 1
            OR COUNT(DISTINCT NULLIF(btrim(current_plan), '')) > 1
            OR COUNT(DISTINCT CASE
                WHEN NULLIF(btrim(company_name), '') IS NULL
                  OR lower(btrim(company_name)) = 'freelance'
                THEN NULL
                ELSE lower(btrim(company_name))
            END) > 1
    ) THEN
        RAISE EXCEPTION
            'Conflicting member names, plans, or companies were found in bookings staging';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM staging.bookings_raw
        WHERE NULLIF(btrim(member_email), '') IS NULL
           OR NULLIF(btrim(member_name), '') IS NULL
           OR NULLIF(btrim(current_plan), '') IS NULL
           OR NULLIF(btrim(resource_name), '') IS NULL
           OR NULLIF(btrim(resource_type), '') IS NULL
           OR upper(btrim(resource_type)) NOT IN ('ROOM', 'DESK')
           OR NULLIF(btrim(hour_starting), '') IS NULL
    ) THEN
        RAISE EXCEPTION
            'A booking source row is missing a required profile, resource, type, or start time';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM staging.bookings_raw source
        LEFT JOIN staging.plans_raw plan
          ON lower(btrim(plan.plan_name)) = lower(btrim(source.current_plan))
        WHERE plan.plan_name IS NULL
    ) THEN
        RAISE EXCEPTION
            'A booking references a current plan missing from plans staging';
    END IF;

    IF EXISTS (
        SELECT lower(btrim(resource_name))
        FROM staging.bookings_raw
        GROUP BY lower(btrim(resource_name))
        HAVING COUNT(DISTINCT upper(btrim(resource_type))) > 1
    ) THEN
        RAISE EXCEPTION
            'A resource name is assigned more than one resource type';
    END IF;

    IF EXISTS (
        SELECT lower(btrim(member_email)), changed_on
        FROM staging.plan_changes_raw
        GROUP BY lower(btrim(member_email)), changed_on
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION
            'A member has multiple plan changes on the same effective date';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM staging.plan_changes_raw pc
        LEFT JOIN staging.bookings_raw b
          ON lower(btrim(b.member_email)) = lower(btrim(pc.member_email))
        WHERE b.member_email IS NULL
    ) THEN
        RAISE EXCEPTION
            'A plan-change row has no matching member profile in bookings staging';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM staging.plan_changes_raw pc
        LEFT JOIN staging.plans_raw old_plan
          ON lower(btrim(old_plan.plan_name)) = lower(btrim(pc.old_plan))
        LEFT JOIN staging.plans_raw new_plan
          ON lower(btrim(new_plan.plan_name)) = lower(btrim(pc.new_plan))
        WHERE old_plan.plan_name IS NULL OR new_plan.plan_name IS NULL
    ) THEN
        RAISE EXCEPTION
            'A plan-change row references a plan missing from plans staging';
    END IF;
END;
$$;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM seed_invoices_source) THEN
        RAISE EXCEPTION 'No invoice rows were loaded from invoices.csv';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM seed_invoices_source
        WHERE NULLIF(btrim(invoice_no), '') IS NULL
           OR NULLIF(btrim(member_email), '') IS NULL
           OR NULLIF(btrim(month), '') IS NULL
           OR btrim(month) !~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
           OR amount_ghs IS NULL
           OR amount_ghs < 0
           OR NULLIF(btrim(status), '') IS NULL
           OR upper(btrim(status)) NOT IN ('ISSUED', 'PAID')
    ) THEN
        RAISE EXCEPTION 'An invoice source row has invalid monthly invoice data';
    END IF;

    IF EXISTS (
        SELECT invoice_no
        FROM seed_invoices_source
        GROUP BY invoice_no
        HAVING COUNT(*) > 1
    ) OR EXISTS (
        SELECT lower(btrim(member_email)), month
        FROM seed_invoices_source
        GROUP BY lower(btrim(member_email)), month
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION 'Invoice numbers and member billing months must be unique';
    END IF;
END;
$$;

CREATE TEMP TABLE seed_duplicate_slots ON COMMIT DROP AS
SELECT
    upper(btrim(resource_type)) AS resource_type,
    btrim(resource_name) AS resource_name,
    hour_starting::timestamp AS hour_starting
FROM staging.bookings_raw
GROUP BY upper(btrim(resource_type)), btrim(resource_name), hour_starting::timestamp
HAVING COUNT(*) > 1;

INSERT INTO company (company_name)
SELECT MIN(btrim(company_name))
FROM staging.bookings_raw
WHERE NULLIF(btrim(company_name), '') IS NOT NULL
  AND lower(btrim(company_name)) <> 'freelance'
GROUP BY lower(btrim(company_name));

WITH profiles AS (
    SELECT
        lower(btrim(member_email)) AS email,
        MIN(btrim(member_name)) AS full_name,
        MIN(CASE
            WHEN NULLIF(btrim(company_name), '') IS NULL
              OR lower(btrim(company_name)) = 'freelance'
            THEN NULL
            ELSE btrim(company_name)
        END) AS company_name
    FROM staging.bookings_raw
    GROUP BY lower(btrim(member_email))
)
INSERT INTO member (company_id, full_name, email)
SELECT
    company.company_id,
    profiles.full_name,
    profiles.email
FROM profiles
LEFT JOIN company
  ON lower(company.company_name) = lower(profiles.company_name);

INSERT INTO member_note (member_id, note_body, created_by)
SELECT DISTINCT
    member.member_id,
    btrim(source.member_notes),
    'Import: bookings.csv; original author unknown'
FROM staging.bookings_raw source
JOIN member ON member.email = lower(btrim(source.member_email))
WHERE NULLIF(btrim(source.member_notes), '') IS NOT NULL;

INSERT INTO plan (plan_name, plan_type)
SELECT DISTINCT btrim(plan_name), 'PHYSICAL'::plan_type
FROM staging.plans_raw;

INSERT INTO plan_version (plan_id, version_name, valid_from)
SELECT plan.plan_id, 'CSV baseline', DATE '2025-01-01'
FROM plan;

-- MODEL.md assumes the undated CSV prices apply through February 2025.
INSERT INTO plan_price_history (
    plan_version_id,
    valid_from,
    valid_to,
    monthly_fee_ghs,
    included_room_hours,
    extra_room_hour_ghs
)
SELECT
    plan_version.plan_version_id,
    DATE '2025-01-01',
    DATE '2025-03-01',
    source.monthly_fee_ghs::numeric(12,2),
    source.included_room_hours::integer,
    source.extra_room_hour_ghs::numeric(12,2)
FROM staging.plans_raw source
JOIN plan ON plan.plan_name = btrim(source.plan_name)
JOIN plan_version ON plan_version.plan_id = plan.plan_id;

CREATE TEMP TABLE seed_plan_changes ON COMMIT DROP AS
SELECT
    lower(btrim(member_email)) AS email,
    btrim(old_plan) AS old_plan,
    btrim(new_plan) AS new_plan,
    changed_on::date AS changed_on,
    COALESCE(
        NULLIF(btrim(changed_by), ''),
        'Import: plan_changes.csv; original actor unknown'
    ) AS changed_by
FROM staging.plan_changes_raw;

CREATE TEMP TABLE seed_plan_baselines ON COMMIT DROP AS
WITH ordered_changes AS (
    SELECT
        pc.*,
        ROW_NUMBER() OVER (
            PARTITION BY email
            ORDER BY changed_on
        ) AS after_start_number
    FROM seed_plan_changes pc
    WHERE pc.changed_on >= DATE '2025-01-01'
),
latest_before_start AS (
    SELECT DISTINCT ON (email)
        email,
        new_plan,
        changed_by
    FROM seed_plan_changes
    WHERE changed_on < DATE '2025-01-01'
    ORDER BY email, changed_on DESC
),
first_after_start AS (
    SELECT email, old_plan, changed_on
    FROM ordered_changes
    WHERE after_start_number = 1
),
member_snapshot AS (
    SELECT
        lower(btrim(member_email)) AS email,
        MIN(btrim(current_plan)) AS current_plan
    FROM staging.bookings_raw
    GROUP BY lower(btrim(member_email))
)
SELECT
    snapshot.email,
    COALESCE(
        prior.new_plan,
        CASE
            WHEN first_change.changed_on > DATE '2025-01-01'
                THEN first_change.old_plan
            WHEN first_change.email IS NULL
                THEN snapshot.current_plan
        END
    ) AS plan_name,
    DATE '2025-01-01' AS valid_from,
    CASE
        WHEN first_change.changed_on > DATE '2025-01-01'
            THEN first_change.changed_on
        ELSE NULL
    END AS valid_to,
    CASE
        WHEN prior.email IS NOT NULL
            THEN 'Import: inferred from plan_changes.csv'
        WHEN first_change.email IS NOT NULL
             AND first_change.changed_on > DATE '2025-01-01'
            THEN 'Import: inferred from plan_changes.csv'
        WHEN first_change.email IS NULL
            THEN 'Import: assumed from current_plan snapshot'
    END AS changed_by
FROM member_snapshot snapshot
LEFT JOIN latest_before_start prior ON prior.email = snapshot.email
LEFT JOIN first_after_start first_change ON first_change.email = snapshot.email
-- A Jan 1 change is inserted as the first effective period below; it needs no baseline row.
WHERE first_change.email IS NULL
   OR first_change.changed_on > DATE '2025-01-01';

INSERT INTO member_plan_history (
    member_id, plan_version_id, valid_from, valid_to, changed_by
)
SELECT
    member.member_id,
    plan_version.plan_version_id,
    baseline.valid_from,
    baseline.valid_to,
    baseline.changed_by
FROM seed_plan_baselines baseline
JOIN member ON member.email = baseline.email
JOIN plan ON plan.plan_name = baseline.plan_name
JOIN plan_version ON plan_version.plan_id = plan.plan_id;

INSERT INTO member_plan_history (
    member_id, plan_version_id, valid_from, valid_to, changed_by
)
SELECT
    member.member_id,
    plan_version.plan_version_id,
    pc.changed_on,
    LEAD(pc.changed_on) OVER (
        PARTITION BY pc.email
        ORDER BY pc.changed_on
    ),
    pc.changed_by
FROM seed_plan_changes pc
JOIN member ON member.email = pc.email
JOIN plan ON plan.plan_name = pc.new_plan
JOIN plan_version ON plan_version.plan_id = plan.plan_id
WHERE pc.changed_on >= DATE '2025-01-01';

CREATE TEMP TABLE seed_invoice_plan_refs ON COMMIT DROP AS
WITH invoice_months AS (
    SELECT
        source.invoice_no,
        source.member_email,
        source.amount_ghs,
        (btrim(source.month) || '-01')::date AS billing_month,
        ((btrim(source.month) || '-01')::date + INTERVAL '1 month')::date - 1
            AS month_end_date
    FROM seed_invoices_source source
),
month_end_plan_prices AS (
    SELECT
        invoice.invoice_no,
        price.plan_price_history_id,
        price.monthly_fee_ghs
    FROM invoice_months invoice
    JOIN member
      ON lower(btrim(member.email)) = lower(btrim(invoice.member_email))
    JOIN member_plan_history member_plan
      ON member_plan.member_id = member.member_id
     AND member_plan.valid_from <= invoice.month_end_date
     AND (member_plan.valid_to IS NULL OR member_plan.valid_to > invoice.month_end_date)
    JOIN plan_version version
      ON version.plan_version_id = member_plan.plan_version_id
     AND version.valid_from <= invoice.month_end_date
     AND (version.valid_to IS NULL OR version.valid_to > invoice.month_end_date)
    JOIN plan_price_history price
      ON price.plan_version_id = member_plan.plan_version_id
     AND price.valid_from <= invoice.month_end_date
     AND (price.valid_to IS NULL OR price.valid_to > invoice.month_end_date)
)
SELECT invoice_no, plan_price_history_id, monthly_fee_ghs
FROM month_end_plan_prices;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM seed_invoices_source source
        JOIN member
          ON lower(btrim(member.email)) = lower(btrim(source.member_email))
        LEFT JOIN seed_invoice_plan_refs plan_ref
          ON plan_ref.invoice_no = source.invoice_no
        WHERE plan_ref.plan_price_history_id IS NULL
    ) THEN
        RAISE EXCEPTION
            'No plan price applies to a matched member at the end of the invoice billing month';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM seed_invoices_source source
        JOIN member
          ON lower(btrim(member.email)) = lower(btrim(source.member_email))
        JOIN seed_invoice_plan_refs plan_ref
          ON plan_ref.invoice_no = source.invoice_no
        WHERE source.amount_ghs <> plan_ref.monthly_fee_ghs
    ) THEN
        RAISE EXCEPTION
            'A source invoice total differs from the member plan fee at billing-month end';
    END IF;
END;
$$;

INSERT INTO invoice (
    invoice_no,
    member_id,
    member_email,
    billing_month,
    plan_price_history_id_for_month,
    total_amount_ghs,
    status
)
SELECT
    source.invoice_no,
    member.member_id,
    lower(btrim(source.member_email)),
    (btrim(source.month) || '-01')::date,
    plan_ref.plan_price_history_id,
    COALESCE(plan_ref.monthly_fee_ghs, source.amount_ghs),
    'DRAFT'::invoice_status
FROM seed_invoices_source source
LEFT JOIN member
  ON lower(btrim(member.email)) = lower(btrim(source.member_email))
LEFT JOIN seed_invoice_plan_refs plan_ref
  ON plan_ref.invoice_no = source.invoice_no;

INSERT INTO invoice_line (
    invoice_id,
    line_type,
    description,
    quantity,
    unit_price_ghs
)
SELECT
    invoice.invoice_id,
    'MONTHLY_PLAN_FEE',
    'Monthly plan fee for ' || to_char(invoice.billing_month, 'YYYY-MM'),
    1,
    invoice.total_amount_ghs
FROM invoice
JOIN seed_invoices_source source
  ON source.invoice_no = invoice.invoice_no;

UPDATE invoice
SET status = 'ISSUED'
FROM seed_invoices_source source
WHERE source.invoice_no = invoice.invoice_no;

UPDATE invoice
SET status = 'PAID'
FROM seed_invoices_source source
WHERE source.invoice_no = invoice.invoice_no
  AND upper(btrim(source.status)) = 'PAID';

INSERT INTO resource (resource_name, resource_type)
SELECT DISTINCT
    btrim(resource_name),
    upper(btrim(resource_type))::resource_type
FROM staging.bookings_raw;

INSERT INTO booking (member_id, resource_id, hour_starting)
SELECT
    member.member_id,
    resource.resource_id,
    source.hour_starting::timestamp
FROM staging.bookings_raw source
JOIN member ON member.email = lower(btrim(source.member_email))
JOIN resource
  ON resource.resource_name = btrim(source.resource_name)
 AND resource.resource_type = upper(btrim(source.resource_type))::resource_type
WHERE NOT EXISTS (
    SELECT 1
    FROM seed_duplicate_slots duplicate
    WHERE duplicate.resource_type = upper(btrim(source.resource_type))
      AND duplicate.resource_name = btrim(source.resource_name)
      AND duplicate.hour_starting = source.hour_starting::timestamp
);

DO $$
DECLARE
    skipped_booking_rows bigint;
    normalized_invoice_rows bigint;
BEGIN
    SELECT COUNT(*)
    INTO skipped_booking_rows
    FROM staging.bookings_raw source
    JOIN seed_duplicate_slots duplicate
      ON duplicate.resource_type = upper(btrim(source.resource_type))
     AND duplicate.resource_name = btrim(source.resource_name)
     AND duplicate.hour_starting = source.hour_starting::timestamp;

    SELECT COUNT(*) INTO normalized_invoice_rows
    FROM invoice;

    RAISE NOTICE 'Seed complete: % conflicting booking rows skipped; % monthly invoices normalized.',
        skipped_booking_rows, normalized_invoice_rows;
END;
$$;

SELECT
    'members' AS seeded_entity,
    COUNT(*) AS rows_loaded
FROM member
UNION ALL
SELECT 'companies', COUNT(*) FROM company
UNION ALL
SELECT 'plans', COUNT(*) FROM plan
UNION ALL
SELECT 'member plan periods', COUNT(*) FROM member_plan_history
UNION ALL
SELECT 'resources', COUNT(*) FROM resource
UNION ALL
SELECT 'bookings', COUNT(*) FROM booking
UNION ALL
SELECT 'invoices normalized', COUNT(*) FROM invoice;

SELECT
    source.booking_id AS source_booking_id,
    source.member_email,
    source.resource_name,
    source.hour_starting,
    'Skipped pending duplicate-booking resolution' AS reason
FROM staging.bookings_raw source
JOIN seed_duplicate_slots duplicate
  ON duplicate.resource_type = upper(btrim(source.resource_type))
 AND duplicate.resource_name = btrim(source.resource_name)
 AND duplicate.hour_starting = source.hour_starting::timestamp
ORDER BY source.booking_id;

COMMIT;
