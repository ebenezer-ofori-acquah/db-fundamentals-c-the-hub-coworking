CREATE OR REPLACE VIEW member_monthly_room_usage AS
SELECT
    b.member_id,
    date_trunc('month', b.hour_starting)::date AS billing_month,
    COUNT(*)::integer AS room_hours_used
FROM booking b
JOIN resource r ON r.resource_id = b.resource_id
WHERE r.resource_type = 'ROOM'
  AND b.status = 'ACTIVE'
GROUP BY b.member_id, date_trunc('month', b.hour_starting)::date;
