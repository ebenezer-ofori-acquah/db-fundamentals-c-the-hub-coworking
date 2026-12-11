# The Hub Coworking Database

PostgreSQL database foundation for The Hub Coworking. The project includes the
business model and design decisions, a constrained normalized schema, CSV
staging and seed scripts, business-question queries, and plain-Java JDBC DAOs
for companies and members.

## Project files

- `MODEL.md` — conceptual and logical ERDs, design rationale, and ambiguity log.
- `BUSINESS_QUESTIONS.md` — reporting requirements and supplied business data.
- `data/` — source CSV exports.
- `sql/schema.sql` — normalized tables, relationships, constraints, audit, and
  the monthly invoice details view.
- `sql/load_csv_staging.sql` — loads booking, plan, and plan-change rows into
  raw staging tables.
- `sql/seed_normalized.sql` — transfers verified staging records and monthly
  invoices into normalized tables.
- `sql/business_questions.sql` — reporting queries and source-data checks.
- `java/` — JDBC DAOs and runnable CRUD demo for `company` and `member`.

## PostgreSQL setup and data load

The local Docker setup uses a container named `postgres`, the PostgreSQL user
`postgres`, and password `lab`. This is a throwaway local-lab password; do not
reuse it for a shared or production database. For new local setups, bind
PostgreSQL to loopback so the port is not exposed to other machines:

```powershell
docker run --name postgres -e POSTGRES_PASSWORD=lab -p 127.0.0.1:5432:5432 -d postgres:17
```

If you already created the container with `-p 5432:5432`, keep using it; do not
run the container-creation command again. Create the project database once:

```powershell
psql -h localhost -p 5432 -U postgres -d postgres -c "CREATE DATABASE labdb;"
```

From the project root, run the schema on an empty `labdb`, load the raw CSVs,
then seed the verified data:

```powershell
psql -h localhost -p 5432 -U postgres -d labdb -v ON_ERROR_STOP=1 -f sql\schema.sql
psql -h localhost -p 5432 -U postgres -d labdb -v ON_ERROR_STOP=1 -f sql\load_csv_staging.sql
psql -h localhost -p 5432 -U postgres -d labdb -v ON_ERROR_STOP=1 -f sql\seed_normalized.sql
```

These are fresh-install scripts. Run them on an empty database; do not rerun
`schema.sql` against a database created with an earlier schema version.

The staging loader clears and reloads the raw staging tables. The seed script
is intended to run once on a fresh normalized schema. It imports verified
companies, members, notes, plans, plan and price history, resources, and
non-conflicting bookings. It also loads monthly invoices directly from
`data\invoices.csv` into `invoice` and `invoice_line`.

The two bookings for Room A at `2025-02-20 11:00` remain in staging and are
reported rather than silently choosing a winner. Each monthly invoice is
stored with one monthly-fee line. The fee comes from the member's plan active
on the last day of the billing month. The seed checks that the source invoice
amount matches that fee and stops on a mismatch. The
`invoice_monthly_details` view lists the plan names held during the month in
effective-date order, and reports the full fee for the month-end plan.
Zainab's RESIDENT and FLEX invoices match their January
and February monthly fees. Invoices without a matching member profile retain
their source email and total.

Run the business queries after loading:

```powershell
psql -h localhost -p 5432 -U postgres -d labdb -v ON_ERROR_STOP=1 -f sql\business_questions.sql
```

## Java DAO tests

The JUnit integration tests exercise company and member CRUD against a dedicated
PostgreSQL test database. Create it once:

```powershell
psql -h localhost -p 5432 -U postgres -d postgres -c "CREATE DATABASE labdb_test;"
```

Open `.env.example` and copy the `HUB_TEST_DB_URL`, `HUB_TEST_DB_USER`, and
`HUB_TEST_DB_PASSWORD` entries into the project-root `.env` file. The tests
require the database name to end in `_test`, create a unique schema per test,
and roll back each transaction. They do not connect to `labdb`.

From the project root, run:

```powershell
mvn -f java\pom.xml test
```

## JDBC demo

The Java 17 demo uses parameterized JDBC DAOs for `company` and `member`. It
requires Java 17 and Maven, a running PostgreSQL server with the schema loaded,
and a project-root `.env` file containing the local JDBC connection settings.
Open `.env.example`, copy its contents into a new `.env` file in the project
root, then replace the placeholder with your local database password.

The `.env` file is git-ignored; do not commit it.

The connection keys are `HUB_DB_URL` (defaults to
`jdbc:postgresql://localhost:5432/labdb`), `HUB_DB_USER` (defaults to
`postgres` for this local lab), and `HUB_DB_PASSWORD` (required).

From PowerShell in the project root, run:

```powershell
mvn -f java\pom.xml clean compile exec:java
```

The Maven Exec plugin is configured in `java/pom.xml`. The demo exercises CRUD
for company and member using one transaction, then rolls it back so no demo
rows or audit changes are retained. Output includes lines similar to:

```text
[JDBC demo] Company read: JDBC demo <random-suffix>
[JDBC demo] Company updated: JDBC demo updated <random-suffix>
[JDBC demo] Member read: JDBC Demo Member (jdbc-demo-<random-suffix>@example.test)
[JDBC demo] Member updated: JDBC Demo Member Updated (jdbc-demo-updated-<random-suffix>@example.test)
[JDBC demo] Company and member deleted inside the demo transaction.
[JDBC demo] CRUD passed; transaction rolled back, no rows saved.
```

## Current status

- **Implemented:** ERDs and ambiguity log; normalized PostgreSQL schema,
  constraints, and audit; raw CSV staging and normalized seed, including
  monthly invoices with month-end plan-fee validation; business reporting
  queries; JDBC CRUD and runnable demo; reusable room-usage and invoice-detail
  views.
