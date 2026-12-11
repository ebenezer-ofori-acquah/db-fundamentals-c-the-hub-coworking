-- Run from the project root with psql. This loads raw CSV rows into staging,
-- clears staging tables first, and reports duplicate resource-hour bookings.
\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS staging;

CREATE TABLE IF NOT EXISTS staging.bookings_raw (
    booking_id    text,
    member_name   text,
    company_name  text,
    member_email  text,
    current_plan  text,
    resource_name text,
    resource_type text,
    hour_starting text,
    member_notes  text
);

CREATE TABLE IF NOT EXISTS staging.invoices_raw (
    invoice_no   text,
    member_email text,
    month        text,
    amount_ghs   text,
    status       text
);

CREATE TABLE IF NOT EXISTS staging.plans_raw (
    plan_name             text,
    monthly_fee_ghs       text,
    included_room_hours   text,
    extra_room_hour_ghs   text
);

CREATE TABLE IF NOT EXISTS staging.plan_changes_raw (
    member_email text,
    old_plan     text,
    new_plan     text,
    changed_on   text,
    changed_by   text
);

TRUNCATE TABLE
    staging.bookings_raw,
    staging.invoices_raw,
    staging.plans_raw,
    staging.plan_changes_raw;

\copy staging.bookings_raw (booking_id, member_name, company_name, member_email, current_plan, resource_name, resource_type, hour_starting, member_notes) FROM 'data\bookings.csv' WITH (FORMAT csv, HEADER true, NULL '')
\copy staging.invoices_raw (invoice_no, member_email, month, amount_ghs, status) FROM 'data\invoices.csv' WITH (FORMAT csv, HEADER true, NULL '')
\copy staging.plans_raw (plan_name, monthly_fee_ghs, included_room_hours, extra_room_hour_ghs) FROM 'data\plans.csv' WITH (FORMAT csv, HEADER true, NULL '')
\copy staging.plan_changes_raw (member_email, old_plan, new_plan, changed_on, changed_by) FROM 'data\plan_changes.csv' WITH (FORMAT csv, HEADER true, NULL '')

COMMIT;

SELECT 'bookings' AS source_file, count(*) AS loaded_rows FROM staging.bookings_raw
UNION ALL
SELECT 'invoices', count(*) FROM staging.invoices_raw
UNION ALL
SELECT 'plans', count(*) FROM staging.plans_raw
UNION ALL
SELECT 'plan_changes', count(*) FROM staging.plan_changes_raw;

SELECT
    resource_type,
    resource_name,
    hour_starting,
    count(*) AS duplicate_rows,
    string_agg(booking_id, ', ' ORDER BY booking_id) AS source_booking_ids
FROM staging.bookings_raw
GROUP BY resource_type, resource_name, hour_starting
HAVING count(*) > 1
ORDER BY resource_type, resource_name, hour_starting;
