-- 1a. Check the number of rows in each main table.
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

-- 1b. Confirm that the final table contains no duplicate active resource-hours.
-- The source-file conflict is checked in the staging query below.
SELECT
    resource_id,
    hour_starting,
    COUNT(*) AS booking_count
FROM booking
WHERE status <> 'CANCELLED'
GROUP BY resource_id, hour_starting
HAVING COUNT(*) > 1
ORDER BY hour_starting, resource_id;

-- 1c. Check for bookings that are not whole-hour bookings.
SELECT booking_id, hour_starting
FROM booking
WHERE EXTRACT(MINUTE FROM hour_starting) <> 0
   OR EXTRACT(SECOND FROM hour_starting) <> 0;

-- 1d. Check plan-history overlaps for one member.
-- Replace the email when investigating a specific member.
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

-- 2. Room utilization: count weekday booking starts from 09:00 through 16:00.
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

-- 3. Sum staged ISSUED/PAID amounts; retain members without invoices and
-- unmatched invoice emails.

WITH staged_revenue AS (
    SELECT
        lower(btrim(i.member_email)) AS email,
        SUM(i.amount_ghs::numeric) FILTER (
            WHERE btrim(i.month) = '2025-01'
        ) AS january_revenue_ghs,
        SUM(i.amount_ghs::numeric) FILTER (
            WHERE btrim(i.month) = '2025-02'
        ) AS february_revenue_ghs
    FROM staging.invoices_raw i
    WHERE upper(btrim(i.status)) IN ('ISSUED', 'PAID')
      AND btrim(i.month) IN ('2025-01', '2025-02')
    GROUP BY lower(btrim(i.member_email))
)
SELECT
    m.member_id,
    COALESCE(m.full_name, '[unmatched staging invoice]') AS member_name,
    COALESCE(m.email, r.email) AS member_email,
    COALESCE(r.january_revenue_ghs, 0) AS january_revenue_ghs,
    COALESCE(r.february_revenue_ghs, 0) AS february_revenue_ghs,
    COALESCE(r.january_revenue_ghs, 0)
        + COALESCE(r.february_revenue_ghs, 0) AS two_month_revenue_ghs
FROM member m
FULL JOIN staged_revenue r ON lower(m.email) = r.email
ORDER BY two_month_revenue_ghs DESC, member_name;

-- Report staged invoice emails that have no matching member profile.
SELECT DISTINCT
    i.member_email,
    'No matching member profile in bookings data' AS issue
FROM staging.invoices_raw i
LEFT JOIN member m
    ON lower(m.email) = lower(btrim(i.member_email))
WHERE m.member_id IS NULL
ORDER BY i.member_email;

-- 4. Compare February room usage with the allowance on the plan active Feb 28.
-- No proration is assumed for plan changes during February (see MODEL.md).

WITH february_room_usage AS (
    SELECT
        b.member_id,
        COUNT(*)::integer AS room_hours_used
    FROM booking b
    JOIN resource r ON r.resource_id = b.resource_id
    WHERE r.resource_type = 'ROOM'
      AND b.status = 'ACTIVE'
      AND b.hour_starting >= TIMESTAMP '2025-02-01 00:00:00'
      AND b.hour_starting < TIMESTAMP '2025-03-01 00:00:00'
    GROUP BY b.member_id
),
plan_on_february_28 AS (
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
LEFT JOIN february_room_usage u
    ON u.member_id = m.member_id
WHERE COALESCE(u.room_hours_used, 0) < pph.included_room_hours
ORDER BY unused_room_hours DESC, m.full_name;

-- 5. Show Zainab's source totals and statuses; reconstruction awaits issue
-- times and charge details.

SELECT
    i.invoice_no,
    i.member_email,
    i.month AS billing_month,
    i.status,
    i.amount_ghs::numeric AS source_amount_ghs,
    'Reconstruction pending: source has no issue time or charge details'
        AS reconstruction_status
FROM staging.invoices_raw i
WHERE lower(btrim(i.member_email)) = 'zainab@sahelfoods.com'
  AND btrim(i.month) IN ('2025-01', '2025-02')
ORDER BY i.month;

-- 6. Find Bright's plan on 2025-01-10 from member-plan history.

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

-- 7. Report the source booking conflict from staging before final loading.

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

