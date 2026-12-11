# The Hub Coworking: Data and Business Questions

Starter materials for the **Database Fundamentals** applied lab. Read the lab brief
alongside these files; it explains the business and how your work is assessed.
There is no starter code: you design and build the database from the brief.

## What you are given

- `data/bookings.csv`, `data/invoices.csv`, `data/plans.csv`, `data/plan_changes.csv`: today's records.
- `BUSINESS_QUESTIONS.md`: the questions your database and SQL must answer, and the
  rule it must enforce. Your schema and queries are checked against it.

The files are exports from how the business keeps its records today. They are messy
on purpose. Read them before you design anything: they show what goes wrong when the
data lives this way.

## Setting up PostgreSQL

The lab uses **PostgreSQL**. The quickest setup is Docker:

```bash
docker run --name postgres -e POSTGRES_PASSWORD=lab -p 5432:5432 -d postgres:17
```

Then connect with pgAdmin or psql to `localhost:5432`, using user `postgres`
and password `lab`. The container is named `postgres`; its default database is
also named `postgres`. Create the project database named `labdb` before running
the schema:

```powershell
psql -h localhost -p 5432 -U postgres -d postgres -c "CREATE DATABASE labdb;"
```

From the project root, run the schema once on the empty `labdb` database, then
load the CSV files into raw staging tables and seed the verified records into
the normalized tables:

```powershell
psql -h localhost -p 5432 -U postgres -d labdb -v ON_ERROR_STOP=1 -f sql\schema.sql
psql -h localhost -p 5432 -U postgres -d labdb -v ON_ERROR_STOP=1 -f sql\load_csv_staging.sql
psql -h localhost -p 5432 -U postgres -d labdb -v ON_ERROR_STOP=1 -f sql\seed_normalized.sql
```

The staging loader uses psql's `\copy` and clears its raw staging tables before
reloading. The seed script imports companies, members, notes, plans, price and
membership history, resources, and non-conflicting bookings. It reports and
skips the known duplicate booking slot until it is resolved. Invoice rows stay
in staging because the source has no issue timestamps or charge details; the
script does not invent either. Run the seed once, after staging is loaded, on a
fresh schema.

This setup connects as the PostgreSQL user `postgres`, so booking and price
audit records identify the actor as `postgres`.

## What you hand in

See the lab brief for the full list. In short:

1. **MODEL.md**, committed before you write any schema: your draft ERD and your
   ambiguity log. Your reviewer reads it, and when it was committed, in the live review.
2. Your schema (DDL) and seed-data scripts, including `sql\seed_normalized.sql`.
   Your constraints must make a double-booked room or desk impossible.
3. Your SQL answers to every question in `BUSINESS_QUESTIONS.md`, each with a one-line note.
4. A Java data-access layer over JDBC for two of your entities, with full create, read,
   update and delete and a small runnable demo. Every query must use parameters: never
   build SQL by pasting values into a string.
5. Your design rationale and one improvement beyond the brief.
