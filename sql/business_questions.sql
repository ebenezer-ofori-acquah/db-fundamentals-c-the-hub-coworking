-- Validation: show row counts for the normalized tables.
SELECT 'member' AS table_name, COUNT(*) AS row_count FROM member
UNION ALL
SELECT 'plan', COUNT(*) FROM plan
UNION ALL
SELECT 'plan_version', COUNT(*) FROM plan_version
UNION ALL
SELECT 'resource', COUNT(*) FROM resource
UNION ALL
SELECT 'booking', COUNT(*) FROM booking
UNION ALL
SELECT 'invoice', COUNT(*) FROM invoice;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM booking
        WHERE status = 'ACTIVE'
        GROUP BY resource_id, hour_starting
        HAVING COUNT(*) > 1
    ) THEN
        RAISE EXCEPTION 'Duplicate active resource-hour bookings found';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM member_plan_history a
        JOIN member_plan_history b
          ON b.member_id = a.member_id
         AND b.member_plan_history_id > a.member_plan_history_id
         AND daterange(a.valid_from, a.valid_to, '[)')
             && daterange(b.valid_from, b.valid_to, '[)')
    ) THEN
        RAISE EXCEPTION 'Overlapping member plan-history periods found';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM plan_price_history a
        JOIN plan_price_history b
          ON b.plan_version_id = a.plan_version_id
         AND b.plan_price_history_id > a.plan_price_history_id
         AND daterange(a.valid_from, a.valid_to, '[)')
             && daterange(b.valid_from, b.valid_to, '[)')
    ) THEN
        RAISE EXCEPTION 'Overlapping plan price-history periods found';
    END IF;
END;
$$;

DO $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM invoice_monthly_details
        WHERE member_id IS NOT NULL
          AND (
              plans IS NULL
              OR monthly_plan_fee_ghs IS NULL
              OR total_amount_ghs <> monthly_plan_fee_ghs
          )
    ) THEN
        RAISE EXCEPTION
            'A matched invoice does not agree with its month-end plan fee and history';
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM invoice_monthly_details
        WHERE lower(btrim(member_email)) = 'bright@voltalabs.com'
          AND billing_month = DATE '2025-01-01'
          AND plans = 'RESIDENT, STUDIO'
          AND monthly_plan_fee_ghs = 2000
          AND total_amount_ghs = 2000
    ) THEN
        RAISE EXCEPTION
            'Bright''s January invoice must list both plans and use the STUDIO monthly fee';
    END IF;
END;
$$;

-- Validation: report duplicate active resource-hours in the normalized table.
SELECT
    resource_id,
    hour_starting,
    COUNT(*) AS booking_count
FROM booking
WHERE status <> 'CANCELLED'
GROUP BY resource_id, hour_starting
HAVING COUNT(*) > 1
ORDER BY hour_starting, resource_id;

-- Validation: report bookings that do not start on a whole hour.
SELECT booking_id, hour_starting
FROM booking
WHERE EXTRACT(MINUTE FROM hour_starting) <> 0
   OR EXTRACT(SECOND FROM hour_starting) <> 0;

-- Validation: inspect one member's plan-history boundaries.
SELECT
    m.email,
    mph.member_plan_history_id,
    mph.valid_from,
    mph.valid_to,
    LAG(mph.valid_to) OVER (
        PARTITION BY mph.member_id
        ORDER BY mph.valid_from
    ) AS previous_valid_to
FROM member_plan_history mph
JOIN member m ON m.member_id = mph.member_id
WHERE m.email = 'zainab@sahelfoods.com'
ORDER BY mph.valid_from;

-- Business question 1: calculate room utilization for weekday starts 09:00–16:00.
-- The LEFT JOIN keeps rooms with no bookings in the result.

WITH february_weekdays AS (
    SELECT day::date
    FROM generate_series(
        DATE '2025-02-01',
        DATE '2025-02-28',
        INTERVAL '1 day'
    ) AS days(day)
    WHERE EXTRACT(ISODOW FROM day) BETWEEN 1 AND 5
),
available_room_hours AS (
    SELECT
        r.resource_id,
        r.resource_name,
        w.day + make_interval(hours => h.hour_number) AS available_hour
    FROM resource r
    CROSS JOIN february_weekdays w
    CROSS JOIN generate_series(9, 16) AS h(hour_number)
    WHERE r.resource_type = 'ROOM'
),
room_usage AS (
    SELECT
        ar.resource_id,
        ar.resource_name,
        COUNT(b.booking_id) AS booked_hours,
        COUNT(*) AS available_hours
    FROM available_room_hours ar
    LEFT JOIN booking b
        ON b.resource_id = ar.resource_id
       AND b.hour_starting = ar.available_hour
       AND b.status <> 'CANCELLED'
    GROUP BY ar.resource_id, ar.resource_name
)
SELECT
    resource_name,
    booked_hours,
    available_hours,
    ROUND(booked_hours::numeric / NULLIF(available_hours, 0) * 100, 2)
        AS utilization_percentage
FROM room_usage
ORDER BY resource_name;

-- Business question 2: sum ISSUED/PAID invoice amounts; retain members without invoices and
-- unmatched invoice emails.

WITH invoice_revenue AS (
    SELECT
        lower(btrim(i.member_email)) AS email,
        SUM(i.total_amount_ghs) FILTER (
            WHERE i.billing_month = DATE '2025-01-01'
        ) AS january_revenue_ghs,
        SUM(i.total_amount_ghs) FILTER (
            WHERE i.billing_month = DATE '2025-02-01'
        ) AS february_revenue_ghs
    FROM invoice i
    WHERE i.status IN ('ISSUED', 'PAID')
      AND i.billing_month IN (DATE '2025-01-01', DATE '2025-02-01')
    GROUP BY lower(btrim(i.member_email))
)
SELECT
    m.member_id,
    COALESCE(m.full_name, '[unmatched invoice email]') AS member_name,
    COALESCE(m.email, r.email) AS member_email,
    COALESCE(r.january_revenue_ghs, 0) AS january_revenue_ghs,
    COALESCE(r.february_revenue_ghs, 0) AS february_revenue_ghs,
    COALESCE(r.january_revenue_ghs, 0)
        + COALESCE(r.february_revenue_ghs, 0) AS two_month_revenue_ghs
FROM member m
FULL JOIN invoice_revenue r ON lower(btrim(m.email)) = r.email
ORDER BY two_month_revenue_ghs DESC, member_name;

-- Report invoice emails that have no matching member profile.
SELECT DISTINCT
    i.member_email,
    'No matching member profile in bookings data' AS issue
FROM invoice i
WHERE i.member_id IS NULL
ORDER BY i.member_email;

-- Business question 3: compare February room usage with the plan active Feb 28.
-- No proration is assumed for plan changes during February (see MODEL.md).

WITH plan_on_february_28 AS (
    SELECT DISTINCT ON (mph.member_id)
        mph.member_id,
        mph.plan_version_id
    FROM member_plan_history mph
    WHERE mph.valid_from <= DATE '2025-02-28'
      AND (mph.valid_to IS NULL OR mph.valid_to > DATE '2025-02-28')
    ORDER BY mph.member_id, mph.valid_from DESC
)
SELECT
    m.full_name,
    m.email,
    p.plan_name,
    pv.version_name,
    COALESCE(u.room_hours_used, 0) AS room_hours_used,
    pph.included_room_hours,
    pph.included_room_hours - COALESCE(u.room_hours_used, 0)
        AS unused_room_hours
FROM member m
JOIN plan_on_february_28 po
    ON po.member_id = m.member_id
JOIN plan_version pv
    ON pv.plan_version_id = po.plan_version_id
JOIN plan p
    ON p.plan_id = pv.plan_id
JOIN plan_price_history pph
    ON pph.plan_version_id = pv.plan_version_id
   AND pph.valid_from <= DATE '2025-02-28'
   AND (pph.valid_to IS NULL OR pph.valid_to > DATE '2025-02-28')
LEFT JOIN member_monthly_room_usage u
    ON u.member_id = m.member_id
   AND u.billing_month = DATE '2025-02-01'
WHERE COALESCE(u.room_hours_used, 0) < pph.included_room_hours
ORDER BY unused_room_hours DESC, m.full_name;

-- Business question 4: compare Zainab's monthly invoice totals with their
-- plan history and the full monthly fee of the plan active at month-end.

SELECT
    invoice_no,
    member_email,
    to_char(billing_month, 'YYYY-MM') AS billing_month,
    status,
    plans,
    monthly_plan_fee_ghs,
    total_amount_ghs AS invoice_total_ghs,
    total_amount_ghs - monthly_plan_fee_ghs AS difference_from_plan_fee_ghs,
    CASE
        WHEN monthly_plan_fee_ghs IS NULL
            THEN 'No member plan price available for billing month'
        WHEN total_amount_ghs = monthly_plan_fee_ghs
            THEN 'Invoice total matches the month-end plan fee'
        ELSE 'Invoice total differs from the month-end plan fee'
    END AS reconciliation
FROM invoice_monthly_details
WHERE lower(btrim(member_email)) = 'zainab@sahelfoods.com'
  AND billing_month IN (DATE '2025-01-01', DATE '2025-02-01')
ORDER BY billing_month;

-- Show the plans held during each invoice month and the fee selected at month-end.

SELECT
    invoice_no,
    member_email,
    to_char(billing_month, 'YYYY-MM') AS billing_month,
    plans,
    monthly_plan_fee_ghs,
    total_amount_ghs,
    status
FROM invoice_monthly_details
ORDER BY billing_month, member_email;

-- Business question 5: find Bright's plan on 2025-01-10 from member-plan history.

SELECT
    m.full_name,
    m.email,
    p.plan_name,
    p.plan_type,
    pv.version_name,
    mph.valid_from,
    mph.valid_to
FROM member m
JOIN member_plan_history mph ON mph.member_id = m.member_id
JOIN plan_version pv ON pv.plan_version_id = mph.plan_version_id
JOIN plan p ON p.plan_id = pv.plan_id
WHERE m.email = 'bright@voltalabs.com'
  AND mph.valid_from <= DATE '2025-01-10'
  AND (mph.valid_to IS NULL OR mph.valid_to > DATE '2025-01-10');

-- Validation: report the conflicting source bookings before final loading.

SELECT
    resource_name,
    resource_type,
    hour_starting,
    COUNT(*) AS duplicate_count,
    STRING_AGG(booking_id, ', ' ORDER BY booking_id) AS source_booking_ids
FROM staging.bookings_raw
WHERE resource_type = 'ROOM'
GROUP BY resource_name, resource_type, hour_starting
HAVING COUNT(*) > 1
ORDER BY hour_starting, resource_name;

