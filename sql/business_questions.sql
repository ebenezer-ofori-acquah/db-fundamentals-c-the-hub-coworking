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

-- A healthy final table should return no rows from the previous query.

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

/* -------------------------------------------------------------------------
 2. How well is each room used in February 2025?
 -------------------------------------------------------------------------

 Business rule from the brief:
 - every listed room is available on weekdays;
 - available hours are 09:00 through 17:00;
 - each booking row represents one hour;
 - rooms with no bookings must still appear.

 The query creates the 2025 weekday/hour calendar first. It then left joins
 bookings. The LEFT JOIN is what keeps unused rooms in the result.
*/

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

/* -------------------------------------------------------------------------
 3. How much revenue does each member bring in January and February?
 -------------------------------------------------------------------------

 Use staged source totals because invoice rows are not yet normalized. The
 FULL JOIN keeps members with no invoices and staged invoices with no profile.
 Draft and void rows are not counted as revenue.
*/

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

/* -------------------------------------------------------------------------
 4. Which members used fewer room hours than their plan included?
 -------------------------------------------------------------------------

 Assumption recorded in MODEL.md:
 - compare February usage with the plan version active on 2025-02-28;
 - only ROOM bookings count against included_room_hours;
 - cancelled bookings do not count.

 The chosen rule does not prorate an allowance when a plan changes during
 February. A different business policy would require updating MODEL.md and
 changing this query.
*/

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

/* -------------------------------------------------------------------------
 5. Show Zainab's source invoice totals while reconstruction is pending
 -------------------------------------------------------------------------

 The source provides totals and statuses, but not issue times or charge
 details. This report preserves the known facts without claiming to explain
 how either total was calculated.
*/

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

/* -------------------------------------------------------------------------
 6. Which plan was Bright Asare on 2025-01-10?
 -------------------------------------------------------------------------

 The date-range condition is the important part. It uses history rather than
 the current plan copied into bookings.csv.
*/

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

/* -------------------------------------------------------------------------
 7. Find the supplied double-booked room before final loading
 -------------------------------------------------------------------------

 If the CSV is still in a staging table, use this version. The staging table
 keeps the bad source row visible while the final booking table stays clean.
*/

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

/* -------------------------------------------------------------------------
 8. A small query-test checklist
 -------------------------------------------------------------------------

 Run each query with these test cases:

 - a room with bookings;
 - a room with no bookings;
 - a member with no invoice;
 - a member with no room bookings;
 - a member whose plan changed;
 - staged invoice totals for January and February while reconstruction is pending;
 - a staged invoice email without a matching member profile;
 - the known duplicate resource-hour row in the staging table.

 A query is not finished only because it returns rows. Check that it returns
 the right rows, includes required zero-activity records, and fails or reports
 invalid data when the business rule is violated.
*/
