/*
 The Hub Coworking - physical PostgreSQL schema

 Run from the project root after creating the database:
   psql -h localhost -p 5432 -U postgres -d labdb -v ON_ERROR_STOP=1 -f sql\schema.sql

 This file creates an empty schema. It does not load CSV data.
 Load the CSVs into staging with sql\load_csv_staging.sql before transforming them.
*/

BEGIN;

/* daterange exclusion constraints need GiST support for equality on bigint. */
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- 1. Controlled values. Plan names remain data; statuses and types use enums.

CREATE TYPE plan_type AS ENUM ('PHYSICAL', 'VIRTUAL');
CREATE TYPE resource_type AS ENUM ('ROOM', 'DESK');
CREATE TYPE booking_status AS ENUM ('ACTIVE', 'CANCELLED');
CREATE TYPE invoice_status AS ENUM ('DRAFT', 'ISSUED', 'PAID', 'VOID');

-- 2. Company and member

CREATE TABLE company (
    company_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    company_name text NOT NULL,
    created_at   timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT uq_company_name UNIQUE (company_name),
    CONSTRAINT ck_company_name_not_blank CHECK (btrim(company_name) <> '')
);

CREATE TABLE member (
    member_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    -- The company link is optional; deleting a company preserves its members.
    company_id  bigint REFERENCES company(company_id) ON DELETE SET NULL,
    full_name   text NOT NULL,
    email       text NOT NULL,
    created_at  timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT ck_member_name_not_blank CHECK (btrim(full_name) <> ''),
    CONSTRAINT ck_member_email_not_blank CHECK (btrim(email) <> '')
);

-- Email is a case-insensitive member identifier; this index prevents duplicates.
CREATE UNIQUE INDEX uq_member_email_lower
    ON member (lower(email));

-- Notes belong to their parent record and are deleted with that parent.
CREATE TABLE member_note (
    member_note_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    member_id      bigint NOT NULL REFERENCES member(member_id) ON DELETE CASCADE,
    note_type      text NOT NULL DEFAULT 'GENERAL',
    note_body      text NOT NULL,
    created_by     text NOT NULL,
    created_at     timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT ck_member_note_body_not_blank CHECK (btrim(note_body) <> ''),
    CONSTRAINT ck_member_note_type_not_blank CHECK (btrim(note_type) <> ''),
    CONSTRAINT ck_member_note_created_by_not_blank CHECK (btrim(created_by) <> '')
);

-- Company notes belong to the company and are deleted with it.
CREATE TABLE company_note (
    company_note_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    company_id      bigint NOT NULL REFERENCES company(company_id) ON DELETE CASCADE,
    note_type       text NOT NULL DEFAULT 'GENERAL',
    note_body       text NOT NULL,
    created_by      text NOT NULL,
    created_at      timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT ck_company_note_body_not_blank CHECK (btrim(note_body) <> ''),
    CONSTRAINT ck_company_note_type_not_blank CHECK (btrim(note_type) <> ''),
    CONSTRAINT ck_company_note_created_by_not_blank CHECK (btrim(created_by) <> '')
);

-- 3. Plans, versions, prices, and entitlements

CREATE TABLE plan (
    plan_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    plan_name text NOT NULL,
    plan_type plan_type NOT NULL,

    CONSTRAINT uq_plan_name UNIQUE (plan_name),
    CONSTRAINT ck_plan_name_not_blank CHECK (btrim(plan_name) <> '')
);

-- Restrict deletion so plan definitions remain while versions refer to them.
CREATE TABLE plan_version (
    plan_version_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    plan_id         bigint NOT NULL REFERENCES plan(plan_id) ON DELETE RESTRICT,
    version_name    text NOT NULL,
    valid_from      date NOT NULL,
    valid_to        date,

    CONSTRAINT uq_plan_version_name UNIQUE (plan_id, version_name),
    CONSTRAINT ck_plan_version_name_not_blank CHECK (btrim(version_name) <> ''),
    CONSTRAINT ck_plan_version_dates CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT ex_plan_version_periods
        EXCLUDE USING gist (
            plan_id WITH =,
            daterange(valid_from, valid_to, '[)') WITH &&
        )
);

CREATE FUNCTION prevent_plan_identity_change()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF (NEW.plan_name IS DISTINCT FROM OLD.plan_name
        OR NEW.plan_type IS DISTINCT FROM OLD.plan_type)
       AND EXISTS (
           SELECT 1
           FROM plan_version
           WHERE plan_id = OLD.plan_id
       ) THEN
        RAISE EXCEPTION 'Plan identity is stable; create a new plan instead of changing its name or type';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_prevent_plan_identity_change
    BEFORE UPDATE OF plan_name, plan_type ON plan
    FOR EACH ROW
    EXECUTE FUNCTION prevent_plan_identity_change();

-- Restrict deletion of members and versions to preserve assignment history.
CREATE TABLE member_plan_history (
    member_plan_history_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    member_id              bigint NOT NULL REFERENCES member(member_id) ON DELETE RESTRICT,
    plan_version_id        bigint NOT NULL REFERENCES plan_version(plan_version_id) ON DELETE RESTRICT,
    valid_from             date NOT NULL,
    valid_to               date,
    changed_by             text NOT NULL,
    changed_at             timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT ck_member_plan_dates CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT ck_member_plan_changed_by_not_blank CHECK (btrim(changed_by) <> ''),
    CONSTRAINT ex_member_plan_periods
        EXCLUDE USING gist (
            member_id WITH =,
            daterange(valid_from, valid_to, '[)') WITH &&
        )
);

CREATE FUNCTION protect_member_plan_history()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Member plan history cannot be deleted';
    END IF;

    IF NEW.member_plan_history_id IS DISTINCT FROM OLD.member_plan_history_id
       OR NEW.member_id IS DISTINCT FROM OLD.member_id
       OR NEW.plan_version_id IS DISTINCT FROM OLD.plan_version_id
       OR NEW.valid_from IS DISTINCT FROM OLD.valid_from THEN
        RAISE EXCEPTION 'A member plan history period cannot change its identity or start date';
    END IF;

    IF OLD.valid_to IS NOT NULL AND NEW.valid_to IS DISTINCT FROM OLD.valid_to THEN
        RAISE EXCEPTION 'A closed member plan history period cannot be reopened or changed';
    END IF;

    NEW.changed_by := OLD.changed_by;
    NEW.changed_at := OLD.changed_at;
    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_protect_member_plan_history
    BEFORE UPDATE OR DELETE ON member_plan_history
    FOR EACH ROW
    EXECUTE FUNCTION protect_member_plan_history();

-- Restrict deletion of plan versions so historical prices remain available.
CREATE TABLE plan_price_history (
    plan_price_history_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    plan_version_id       bigint NOT NULL REFERENCES plan_version(plan_version_id) ON DELETE RESTRICT,
    valid_from            date NOT NULL,
    valid_to              date,
    monthly_fee_ghs       numeric(12,2) NOT NULL,
    included_room_hours   integer NOT NULL,
    extra_room_hour_ghs   numeric(12,2) NOT NULL,

    CONSTRAINT ck_price_dates CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT ck_monthly_fee_nonnegative CHECK (monthly_fee_ghs >= 0),
    CONSTRAINT ck_included_hours_nonnegative CHECK (included_room_hours >= 0),
    CONSTRAINT ck_extra_hour_price_nonnegative CHECK (extra_room_hour_ghs >= 0),
    CONSTRAINT ex_plan_price_periods
        EXCLUDE USING gist (
            plan_version_id WITH =,
            daterange(valid_from, valid_to, '[)') WITH &&
        )
);

CREATE TABLE plan_price_history_audit (
    plan_price_history_audit_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    -- Keep the audit trail while the historical price row exists.
    plan_price_history_id       bigint NOT NULL
        REFERENCES plan_price_history(plan_price_history_id) ON DELETE RESTRICT,
    action                      text NOT NULL,
    old_values                  jsonb,
    new_values                  jsonb,
    changed_by                  text NOT NULL,
    changed_at                  timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT ck_plan_price_audit_action CHECK (action IN ('INSERT', 'UPDATE')),
    CONSTRAINT ck_plan_price_audit_changed_by_not_blank CHECK (btrim(changed_by) <> '')
);

CREATE FUNCTION protect_referenced_plan_price_change()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM invoice
        WHERE plan_price_history_id_for_month = OLD.plan_price_history_id
          AND status <> 'DRAFT'
    ) AND (
        NEW.plan_version_id IS DISTINCT FROM OLD.plan_version_id
        OR NEW.valid_from IS DISTINCT FROM OLD.valid_from
        OR NEW.monthly_fee_ghs IS DISTINCT FROM OLD.monthly_fee_ghs
        OR NEW.included_room_hours IS DISTINCT FROM OLD.included_room_hours
        OR NEW.extra_room_hour_ghs IS DISTINCT FROM OLD.extra_room_hour_ghs
    ) THEN
        RAISE EXCEPTION 'A price row referenced by a non-draft invoice cannot have its plan or price changed';
    END IF;

    IF NEW.valid_to IS DISTINCT FROM OLD.valid_to
       AND OLD.valid_to IS NOT NULL THEN
        RAISE EXCEPTION 'A closed price period cannot be reopened or changed';
    END IF;

    IF NEW.valid_to IS NOT NULL AND EXISTS (
        SELECT 1
        FROM invoice
        WHERE plan_price_history_id_for_month = OLD.plan_price_history_id
          AND status <> 'DRAFT'
          AND (billing_month + INTERVAL '1 month')::date > NEW.valid_to
    ) THEN
        RAISE EXCEPTION 'A price period cannot end before an invoice that references it';
    END IF;

    RETURN NEW;
END;
$$;

CREATE FUNCTION write_plan_price_history_audit()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    actor_name text := session_user::text;
BEGIN
    IF TG_OP = 'INSERT' THEN
        INSERT INTO plan_price_history_audit (
            plan_price_history_id, action, old_values, new_values, changed_by, changed_at
        )
        VALUES (
            NEW.plan_price_history_id, 'INSERT', NULL, to_jsonb(NEW), actor_name, clock_timestamp()
        );
    ELSE
        INSERT INTO plan_price_history_audit (
            plan_price_history_id, action, old_values, new_values, changed_by, changed_at
        )
        VALUES (
            NEW.plan_price_history_id, 'UPDATE', to_jsonb(OLD), to_jsonb(NEW), actor_name, clock_timestamp()
        );
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_protect_referenced_plan_price_change
    BEFORE UPDATE ON plan_price_history
    FOR EACH ROW
    EXECUTE FUNCTION protect_referenced_plan_price_change();

CREATE TRIGGER trg_write_plan_price_history_audit
    AFTER INSERT OR UPDATE ON plan_price_history
    FOR EACH ROW
    EXECUTE FUNCTION write_plan_price_history_audit();

-- Restrict deletion so plan versions retain their entitlement definitions.
CREATE TABLE plan_entitlement (
    plan_entitlement_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    plan_version_id     bigint NOT NULL REFERENCES plan_version(plan_version_id) ON DELETE RESTRICT,
    entitlement_code    text NOT NULL,
    quantity            numeric(12,2),
    value_text          text,

    CONSTRAINT uq_plan_entitlement UNIQUE (plan_version_id, entitlement_code),
    CONSTRAINT ck_entitlement_code_not_blank CHECK (btrim(entitlement_code) <> ''),
    CONSTRAINT ck_entitlement_quantity_nonnegative CHECK (quantity IS NULL OR quantity >= 0),
    CONSTRAINT ck_entitlement_has_value CHECK (quantity IS NOT NULL OR value_text IS NOT NULL)
);

CREATE FUNCTION prevent_referenced_plan_version_change()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    has_dependents boolean;
BEGIN
    has_dependents :=
        EXISTS (
            SELECT 1 FROM member_plan_history
            WHERE plan_version_id = OLD.plan_version_id
        )
        OR EXISTS (
            SELECT 1 FROM plan_price_history
            WHERE plan_version_id = OLD.plan_version_id
        )
        OR EXISTS (
            SELECT 1 FROM plan_entitlement
            WHERE plan_version_id = OLD.plan_version_id
        );

    IF has_dependents AND (
        NEW.plan_id IS DISTINCT FROM OLD.plan_id
        OR NEW.version_name IS DISTINCT FROM OLD.version_name
        OR NEW.valid_from IS DISTINCT FROM OLD.valid_from
    ) THEN
        RAISE EXCEPTION 'A referenced plan version is historical; create a new version instead of changing its identity';
    END IF;

    IF has_dependents AND NEW.valid_to IS DISTINCT FROM OLD.valid_to THEN
        IF OLD.valid_to IS NOT NULL OR NEW.valid_to IS NULL THEN
            RAISE EXCEPTION 'A closed plan version cannot be reopened';
        END IF;

        IF EXISTS (
            SELECT 1
            FROM member_plan_history
            WHERE plan_version_id = OLD.plan_version_id
              AND (valid_from >= NEW.valid_to OR valid_to IS NULL OR valid_to > NEW.valid_to)
        ) OR EXISTS (
            SELECT 1
            FROM plan_price_history
            WHERE plan_version_id = OLD.plan_version_id
              AND (valid_from >= NEW.valid_to OR valid_to IS NULL OR valid_to > NEW.valid_to)
        ) THEN
            RAISE EXCEPTION 'Close dependent history periods before closing the plan version';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_prevent_referenced_plan_version_change
    BEFORE UPDATE OF plan_id, version_name, valid_from, valid_to ON plan_version
    FOR EACH ROW
    EXECUTE FUNCTION prevent_referenced_plan_version_change();

-- 4. Bookable resources and bookings

CREATE TABLE resource (
    resource_id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    resource_name text NOT NULL,
    resource_type resource_type NOT NULL,
    created_at    timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT uq_resource_name UNIQUE (resource_name),
    CONSTRAINT ck_resource_name_not_blank CHECK (btrim(resource_name) <> '')
);

-- Restrict deletion so member and resource records remain while bookings refer to them.
CREATE TABLE booking (
    booking_id    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    member_id     bigint NOT NULL REFERENCES member(member_id) ON DELETE RESTRICT,
    resource_id   bigint NOT NULL REFERENCES resource(resource_id) ON DELETE RESTRICT,
    hour_starting timestamp NOT NULL,
    status        booking_status NOT NULL DEFAULT 'ACTIVE',

    CONSTRAINT ck_booking_on_hour CHECK (
        date_trunc('hour', hour_starting) = hour_starting
    ),
    CONSTRAINT ck_booking_weekday CHECK (
        EXTRACT(ISODOW FROM hour_starting) BETWEEN 1 AND 5
    ),
    CONSTRAINT ck_booking_business_hour CHECK (
        EXTRACT(HOUR FROM hour_starting) BETWEEN 9 AND 16
    )
);

-- Cancelled bookings remain in history but release the resource-hour.
CREATE UNIQUE INDEX uq_active_resource_hour
    ON booking (resource_id, hour_starting)
    WHERE status = 'ACTIVE';

CREATE INDEX ix_booking_member_hour
    ON booking (member_id, hour_starting);

-- Restrict deletion of bookings so their audit history is retained.
CREATE TABLE booking_history (
    booking_history_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    booking_id         bigint NOT NULL REFERENCES booking(booking_id) ON DELETE RESTRICT,
    action             text NOT NULL,
    old_values         jsonb,
    new_values         jsonb,
    changed_by         text NOT NULL,
    changed_at         timestamptz NOT NULL DEFAULT now(),

    CONSTRAINT ck_booking_action_not_blank CHECK (btrim(action) <> ''),
    CONSTRAINT ck_booking_history_changed_by_not_blank CHECK (btrim(changed_by) <> '')
);

-- Audit actors use session_user; a shared login identifies only that account.
CREATE FUNCTION write_booking_history()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    actor_name text := session_user::text;
    history_action text;
BEGIN
    IF TG_OP = 'INSERT' THEN
        history_action := 'CREATE';
        INSERT INTO booking_history (booking_id, action, new_values, changed_by, changed_at)
        VALUES (NEW.booking_id, history_action, to_jsonb(NEW), actor_name, clock_timestamp());
    ELSE
        IF OLD.status IS DISTINCT FROM NEW.status AND NEW.status = 'CANCELLED' THEN
            history_action := 'CANCEL';
        ELSIF OLD.status = 'CANCELLED' AND NEW.status = 'ACTIVE' THEN
            history_action := 'REACTIVATE';
        ELSE
            history_action := 'UPDATE';
        END IF;

        INSERT INTO booking_history (
            booking_id, action, old_values, new_values, changed_by, changed_at
        )
        VALUES (
            NEW.booking_id, history_action, to_jsonb(OLD), to_jsonb(NEW), actor_name, clock_timestamp()
        );
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_write_booking_history
    AFTER INSERT OR UPDATE ON booking
    FOR EACH ROW
    EXECUTE FUNCTION write_booking_history();

CREATE FUNCTION prevent_audit_record_mutation()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'INSERT' AND pg_trigger_depth() > 1 THEN
        RETURN NEW;
    END IF;

    RAISE EXCEPTION 'Audit records can only be written by their audit trigger';
END;
$$;

CREATE TRIGGER trg_prevent_booking_history_mutation
    BEFORE INSERT OR UPDATE OR DELETE ON booking_history
    FOR EACH ROW
    EXECUTE FUNCTION prevent_audit_record_mutation();

CREATE TRIGGER trg_prevent_plan_price_audit_mutation
    BEFORE INSERT OR UPDATE OR DELETE ON plan_price_history_audit
    FOR EACH ROW
    EXECUTE FUNCTION prevent_audit_record_mutation();

CREATE VIEW member_monthly_room_usage AS
SELECT
    b.member_id,
    date_trunc('month', b.hour_starting)::date AS billing_month,
    COUNT(*)::integer AS room_hours_used
FROM booking b
JOIN resource r ON r.resource_id = b.resource_id
WHERE r.resource_type = 'ROOM'
  AND b.status = 'ACTIVE'
GROUP BY b.member_id, date_trunc('month', b.hour_starting)::date;

-- 5. Invoices and invoice lines

-- Restrict deletion to preserve invoice history and its member, company, and plan references.
CREATE TABLE invoice (
    invoice_id                    bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    invoice_no                    text NOT NULL,
    member_id                     bigint REFERENCES member(member_id) ON DELETE RESTRICT,
    member_email                  text NOT NULL,
    bill_to_company_id            bigint REFERENCES company(company_id) ON DELETE RESTRICT,
    billing_month                 date NOT NULL,
    plan_price_history_id_for_month bigint
        REFERENCES plan_price_history(plan_price_history_id) ON DELETE RESTRICT,
    total_amount_ghs              numeric(12,2) NOT NULL,
    status                        invoice_status NOT NULL DEFAULT 'DRAFT',

    CONSTRAINT uq_invoice_no UNIQUE (invoice_no),
    CONSTRAINT uq_member_billing_month UNIQUE (member_id, billing_month),
    CONSTRAINT ck_invoice_no_not_blank CHECK (btrim(invoice_no) <> ''),
    CONSTRAINT ck_invoice_member_email_not_blank CHECK (btrim(member_email) <> ''),
    CONSTRAINT ck_invoice_member_plan_consistency CHECK (
        (member_id IS NULL) = (plan_price_history_id_for_month IS NULL)
    ),
    CONSTRAINT ck_invoice_billing_month_first_day CHECK (
        billing_month = date_trunc('month', billing_month)::date
    ),
    CONSTRAINT ck_invoice_total_amount_nonnegative CHECK (total_amount_ghs >= 0)
);

CREATE UNIQUE INDEX uq_invoice_email_billing_month
    ON invoice (lower(btrim(member_email)), billing_month);

CREATE FUNCTION validate_invoice_plan_for_month()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    month_end_date date;
BEGIN
    month_end_date := (NEW.billing_month + INTERVAL '1 month')::date - 1;

    IF NEW.plan_price_history_id_for_month IS NOT NULL THEN
        IF NOT EXISTS (
            SELECT 1
            FROM plan_price_history price
            JOIN plan_version version
              ON version.plan_version_id = price.plan_version_id
            JOIN member_plan_history member_plan
              ON member_plan.plan_version_id = price.plan_version_id
            WHERE price.plan_price_history_id = NEW.plan_price_history_id_for_month
              AND price.monthly_fee_ghs = NEW.total_amount_ghs
              AND member_plan.member_id = NEW.member_id
              AND member_plan.valid_from <= month_end_date
              AND (member_plan.valid_to IS NULL OR member_plan.valid_to > month_end_date)
              AND price.valid_from <= month_end_date
              AND (price.valid_to IS NULL OR price.valid_to > month_end_date)
              AND version.valid_from <= month_end_date
              AND (version.valid_to IS NULL OR version.valid_to > month_end_date)
        ) THEN
            RAISE EXCEPTION
                'Invoice total and plan price must match the member plan active at billing-month end';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_validate_invoice_plan_for_month
    BEFORE INSERT OR UPDATE ON invoice
    FOR EACH ROW
    EXECUTE FUNCTION validate_invoice_plan_for_month();

CREATE FUNCTION validate_invoices_after_member_plan_change()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF EXISTS (
        SELECT 1
        FROM invoice
        WHERE invoice.member_id = NEW.member_id
          AND invoice.status <> 'DRAFT'
          AND NOT EXISTS (
              SELECT 1
              FROM plan_price_history price
              JOIN plan_version version
                ON version.plan_version_id = price.plan_version_id
              JOIN member_plan_history member_plan
                ON member_plan.plan_version_id = price.plan_version_id
               AND member_plan.member_id = invoice.member_id
              WHERE price.plan_price_history_id =
                    invoice.plan_price_history_id_for_month
                AND price.monthly_fee_ghs = invoice.total_amount_ghs
                AND member_plan.valid_from <=
                    ((invoice.billing_month + INTERVAL '1 month')::date - 1)
                AND (
                    member_plan.valid_to IS NULL
                    OR member_plan.valid_to >
                       ((invoice.billing_month + INTERVAL '1 month')::date - 1)
                )
                AND price.valid_from <=
                    ((invoice.billing_month + INTERVAL '1 month')::date - 1)
                AND (
                    price.valid_to IS NULL
                    OR price.valid_to >
                       ((invoice.billing_month + INTERVAL '1 month')::date - 1)
                )
                AND version.valid_from <=
                    ((invoice.billing_month + INTERVAL '1 month')::date - 1)
                AND (
                    version.valid_to IS NULL
                    OR version.valid_to >
                       ((invoice.billing_month + INTERVAL '1 month')::date - 1)
                )
          )
    ) THEN
        RAISE EXCEPTION
            'A member-plan change would invalidate an issued invoice fee or plan';
    END IF;

    RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER trg_validate_invoices_after_member_plan_change
    AFTER INSERT OR UPDATE ON member_plan_history
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW
    EXECUTE FUNCTION validate_invoices_after_member_plan_change();

CREATE FUNCTION protect_invoice_after_issue()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        IF OLD.status <> 'DRAFT' THEN
            RAISE EXCEPTION 'An issued invoice cannot be deleted';
        END IF;
        RETURN OLD;
    END IF;

    IF OLD.status <> 'DRAFT' THEN
        IF ROW(
            NEW.invoice_id,
            NEW.invoice_no,
            NEW.member_id,
            NEW.member_email,
            NEW.bill_to_company_id,
            NEW.billing_month,
            NEW.plan_price_history_id_for_month,
            NEW.total_amount_ghs
        ) IS DISTINCT FROM ROW(
            OLD.invoice_id,
            OLD.invoice_no,
            OLD.member_id,
            OLD.member_email,
            OLD.bill_to_company_id,
            OLD.billing_month,
            OLD.plan_price_history_id_for_month,
            OLD.total_amount_ghs
        ) THEN
            RAISE EXCEPTION 'An issued invoice cannot be edited';
        END IF;

        IF NEW.status IS DISTINCT FROM OLD.status
           AND NOT (OLD.status = 'ISSUED' AND NEW.status IN ('PAID', 'VOID')) THEN
            RAISE EXCEPTION 'An issued invoice can only be marked paid or void';
        END IF;
    ELSIF NEW.status NOT IN ('DRAFT', 'ISSUED') THEN
        RAISE EXCEPTION 'A draft invoice can only be issued or remain a draft';
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_protect_invoice_after_issue
    BEFORE UPDATE OR DELETE ON invoice
    FOR EACH ROW
    EXECUTE FUNCTION protect_invoice_after_issue();

-- Restrict deletion to preserve invoice lines and their booking references.
CREATE TABLE invoice_line (
    invoice_line_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    invoice_id      bigint NOT NULL REFERENCES invoice(invoice_id) ON DELETE RESTRICT,
    booking_id      bigint REFERENCES booking(booking_id) ON DELETE RESTRICT,
    line_type       text NOT NULL,
    description     text NOT NULL,
    quantity        numeric(12,2) NOT NULL,
    unit_price_ghs  numeric(12,2) NOT NULL,
    line_amount_ghs numeric(12,2) GENERATED ALWAYS AS
        (round(quantity * unit_price_ghs, 2)) STORED,

    CONSTRAINT ck_invoice_line_type_not_blank CHECK (btrim(line_type) <> ''),
    CONSTRAINT ck_invoice_line_description_not_blank CHECK (btrim(description) <> ''),
    CONSTRAINT ck_invoice_line_quantity_nonnegative CHECK (quantity >= 0),
    CONSTRAINT ck_invoice_line_unit_price_nonnegative CHECK (unit_price_ghs >= 0)
);

CREATE FUNCTION protect_invoice_line_after_issue()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    old_parent_status invoice_status;
    new_parent_status invoice_status;
    parent_invoice_id bigint;
    invoice_member_id bigint;
    booking_member_id bigint;
BEGIN
    IF TG_OP = 'UPDATE' AND NEW.invoice_id IS DISTINCT FROM OLD.invoice_id THEN
        PERFORM invoice_id
        FROM invoice
        WHERE invoice_id IN (OLD.invoice_id, NEW.invoice_id)
        ORDER BY invoice_id
        FOR UPDATE;

        SELECT status INTO old_parent_status
        FROM invoice
        WHERE invoice_id = OLD.invoice_id;

        SELECT status INTO new_parent_status
        FROM invoice
        WHERE invoice_id = NEW.invoice_id;

        IF old_parent_status IS DISTINCT FROM 'DRAFT'
           OR new_parent_status IS DISTINCT FROM 'DRAFT' THEN
            RAISE EXCEPTION 'Invoice lines can only be moved between draft invoices';
        END IF;
    ELSE
        IF TG_OP = 'DELETE' THEN
            parent_invoice_id := OLD.invoice_id;
        ELSE
            parent_invoice_id := NEW.invoice_id;
        END IF;

        SELECT status
        INTO new_parent_status
        FROM invoice
        WHERE invoice_id = parent_invoice_id
        FOR UPDATE;

        IF NOT FOUND THEN
            RAISE EXCEPTION 'The invoice for this line does not exist';
        END IF;

        IF new_parent_status <> 'DRAFT' THEN
            RAISE EXCEPTION 'Lines on an issued invoice cannot be inserted, edited, or deleted';
        END IF;
    END IF;

    IF TG_OP = 'DELETE' THEN
        RETURN OLD;
    END IF;

    IF NEW.booking_id IS NOT NULL THEN
        SELECT member_id
        INTO invoice_member_id
        FROM invoice
        WHERE invoice_id = NEW.invoice_id;

        SELECT member_id
        INTO booking_member_id
        FROM booking
        WHERE booking_id = NEW.booking_id;

        IF invoice_member_id IS DISTINCT FROM booking_member_id THEN
            RAISE EXCEPTION 'An invoice line can only charge a booking made by the invoice member';
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

CREATE TRIGGER trg_protect_invoice_line_after_issue
    BEFORE INSERT OR UPDATE OR DELETE ON invoice_line
    FOR EACH ROW
    EXECUTE FUNCTION protect_invoice_line_after_issue();

CREATE FUNCTION assert_invoice_total_matches_lines(target_invoice_id bigint)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
    invoice_state invoice_status;
    invoice_total numeric(12,2);
    line_count bigint;
    lines_total numeric;
BEGIN
    SELECT i.status, i.total_amount_ghs, COUNT(il.invoice_line_id),
           COALESCE(SUM(il.line_amount_ghs), 0)
    INTO invoice_state, invoice_total, line_count, lines_total
    FROM invoice i
    LEFT JOIN invoice_line il ON il.invoice_id = i.invoice_id
    WHERE i.invoice_id = target_invoice_id
    GROUP BY i.invoice_id;

    IF NOT FOUND OR invoice_state = 'DRAFT' THEN
        RETURN;
    END IF;

    IF line_count = 0 OR invoice_total IS DISTINCT FROM lines_total THEN
        RAISE EXCEPTION
            'Issued invoice % must have lines whose total equals the invoice total (invoice %, lines %)',
            target_invoice_id, invoice_total, lines_total;
    END IF;
END;
$$;

CREATE FUNCTION check_invoice_total_after_change()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
    IF TG_TABLE_NAME = 'invoice' THEN
        PERFORM assert_invoice_total_matches_lines(NEW.invoice_id);
    ELSIF TG_OP = 'DELETE' THEN
        PERFORM assert_invoice_total_matches_lines(OLD.invoice_id);
    ELSE
        PERFORM assert_invoice_total_matches_lines(NEW.invoice_id);
        IF OLD.invoice_id IS DISTINCT FROM NEW.invoice_id THEN
            PERFORM assert_invoice_total_matches_lines(OLD.invoice_id);
        END IF;
    END IF;

    RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER trg_check_invoice_total
    AFTER INSERT OR UPDATE ON invoice
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW
    EXECUTE FUNCTION check_invoice_total_after_change();

CREATE CONSTRAINT TRIGGER trg_check_invoice_line_total
    AFTER INSERT OR UPDATE OR DELETE ON invoice_line
    DEFERRABLE INITIALLY DEFERRED
    FOR EACH ROW
    EXECUTE FUNCTION check_invoice_total_after_change();

CREATE VIEW invoice_monthly_details AS
WITH invoice_plan_periods AS (
    SELECT
        invoice.invoice_id,
        plan.plan_name,
        MIN(GREATEST(member_plan.valid_from, invoice.billing_month)) AS first_day_in_month
    FROM invoice
    JOIN member_plan_history member_plan
      ON member_plan.member_id = invoice.member_id
     AND member_plan.valid_from < (invoice.billing_month + INTERVAL '1 month')::date
     AND (member_plan.valid_to IS NULL OR member_plan.valid_to > invoice.billing_month)
    JOIN plan_version version
      ON version.plan_version_id = member_plan.plan_version_id
    JOIN plan
      ON plan.plan_id = version.plan_id
    GROUP BY invoice.invoice_id, plan.plan_name
),
invoice_plans AS (
    SELECT
        invoice_id,
        string_agg(plan_name, ', ' ORDER BY first_day_in_month, plan_name) AS plans
    FROM invoice_plan_periods
    GROUP BY invoice_id
)
SELECT
    invoice.invoice_id,
    invoice.invoice_no,
    invoice.member_id,
    invoice.member_email,
    invoice.bill_to_company_id,
    invoice.billing_month,
    invoice_plans.plans,
    price.monthly_fee_ghs AS monthly_plan_fee_ghs,
    invoice.total_amount_ghs,
    invoice.status
FROM invoice
LEFT JOIN invoice_plans
  ON invoice_plans.invoice_id = invoice.invoice_id
LEFT JOIN plan_price_history price
  ON price.plan_price_history_id = invoice.plan_price_history_id_for_month;

COMMIT;
