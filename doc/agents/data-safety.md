# Data safety: migrations and data tasks

Read this before you write or change a migration, a rake task, a backfill, a job that rewrites rows, or any code path that deletes or overwrites stored data. The rules in `AGENTS.md` under "Data safety comes first" still apply; this page adds how to follow them.

## Before you start

- Never run anything against the production database, and never point a local tool at production credentials.
- Development credentials can reach live outside services (Shopify, Google). A rehearsal or cleanup changes the scratch database with SQL or the app's own code paths only; it never calls an outside service.
- Restore a recent backup into a scratch database and rehearse there. Drop the scratch database when you are done.

## Deleting or overwriting rows

- A migration or task that deletes or overwrites rows needs a written recovery plan and the maintainers' approval for that specific case. Without both, do not write it.
- Prefer blocking the action with a clear message, or hiding the row, over destroying it.
- Never add `dependent: :delete_all` or `dependent: :destroy` to reach rows that hold history (payments, sessions, bookings, awards) without that approval.

## Copy, do not move

- Keep the old column or table. Write the new shape beside it and record what changed (for example a table of old value, new value and row id written in the same transaction).
- `down` restores the data exactly, not only the schema. If the data changed since `up` so that an exact restore is impossible, `down` stops, changes nothing and names the rows.
- Running `up` twice must change nothing the second time.

## Constraints and indexes

- Hard invariants go in the database: foreign keys, `NOT NULL`, unique indexes, check constraints.
- A new unique index or check first looks for rows that break it. If any exist, the migration stops with a message listing them; it never removes or rewrites them to make the index fit.
- Two checks read the structure: `bin/schema-drift` (the schema files are what the migrations give, and the new migrations roll back) and `spec/config/schema_rules_spec.rb` (keys, indexes, `NOT NULL`); see "Schema checks" in `doc/maintenance.md`.
- Build large indexes concurrently and cap lock waits; read the recent migrations in `db/migrate/` for the pattern this repository uses.

## Rehearse and record

- On the scratch database: count the rows of every table you touch before `up`, after `up` and after `down`. The counts after `down` match the counts before.
- Compare the rows themselves, not only the counts, for every column you rewrite (a checksum per row is enough).
- Every data migration says in a comment how its `down` was rehearsed: on what (a copy of a recent backup), the row counts, and the result. No names, no personal data, no production values.
- A data migration gets a spec in `spec/migrations/` that runs `up`, checks the rows, runs `down` and checks they are back.

## Running it twice

- A task or job that can run twice claims its work atomically (a row lock, a unique key, or a status change in one `UPDATE ... WHERE`) and is safe to run again.
- Pass a stable idempotency key to an outside service so a retry does not repeat a payment, an order or a mail.

## Shipping it

- Put the migration in its own commit, ahead of the code that uses it (see `doc/agents/git-and-prs.md`).
- Describe any manual deploy step, the read-only checks to run before and after, and how to roll back in `doc/maintenance.md`.
