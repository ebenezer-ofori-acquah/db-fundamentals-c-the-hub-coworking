# The Hub Coworking Database

PostgreSQL database foundation for The Hub Coworking. The project includes the
business model and design decisions, a constrained normalized schema, CSV
staging and seed scripts, business-question queries, and plain-Java JDBC DAOs
for companies and members.

## Project files

- `MODEL.md` — conceptual and logical ERDs, design rationale, and ambiguity log.
- `BUSINESS_QUESTIONS.md` — reporting requirements and supplied business data.
- `data/` — source CSV exports.
- `sql/schema.sql` — normalized tables, relationships, constraints, and audit.
- `sql/load_csv_staging.sql` — loads source CSV rows into raw staging tables.
- `sql/seed_normalized.sql` — transfers verified staging records into normalized
  tables.
- `sql/create_member_monthly_room_usage_view.sql` — installs or updates the
  reusable monthly room-usage view on an existing database.
- `sql/business_questions.sql` — reporting queries and source-data checks.
- `java/` — JDBC DAOs and runnable CRUD demo for `company` and `member`.

## PostgreSQL setup and data load

The local Docker setup uses a container named `postgres`, the PostgreSQL user
`postgres`, and password `lab`. Run this only when creating the container:

```powershell
docker run --name postgres -e POSTGRES_PASSWORD=lab -p 5432:5432 -d postgres:17
```

Create the project database once:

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

The staging loader clears and reloads the raw staging tables. The seed script
is intended to run once on a fresh normalized schema. It imports verified
companies, members, notes, plans, plan and price history, resources, and
non-conflicting bookings.

The two bookings for Room A at `2025-02-20 11:00` remain in staging and are
reported rather than silently choosing a winner. Invoice rows also remain in
staging: the supplied invoice CSV has no issue timestamps or charge details,
so the project does not invent them. Revenue is reported from the staged
invoice totals; invoice reconstruction is explicitly pending those missing
facts. The staged invoice whose email has no matching booking profile is
included in the revenue report and reported separately.

The schema creates `member_monthly_room_usage` on a fresh database. If you
already created `labdb` before adding this feature, install the view once:

```powershell
psql -h localhost -p 5432 -U postgres -d labdb -v ON_ERROR_STOP=1 -f sql\create_member_monthly_room_usage_view.sql
```

Run the business queries after loading:

```powershell
psql -h localhost -p 5432 -U postgres -d labdb -v ON_ERROR_STOP=1 -f sql\business_questions.sql
```

## JDBC demo

The Java 17 demo uses parameterized JDBC DAOs for `company` and `member`. It
requires Java 17 and Maven, a running PostgreSQL server with the schema loaded,
and a project-root `.env` file containing the local JDBC connection settings.
The `.env` file is git-ignored; do not commit it. Operating-system environment
variables override values from `.env`.

From PowerShell in the project root, run:

```powershell
mvn -f java\pom.xml compile exec:java
```

The demo creates, reads, updates, and deletes uniquely named company and
member rows, then removes its rows when it finishes.

## Current status

- **Implemented:** ERDs and ambiguity log; normalized PostgreSQL schema,
  constraints, and audit; raw CSV staging and normalized seed; business
  reporting queries; JDBC CRUD and runnable demo; a reusable monthly room-usage
  view used by the under-use report.
- **Known data limitation:** invoice reconstruction awaits issue times and
  charge details from the business.
