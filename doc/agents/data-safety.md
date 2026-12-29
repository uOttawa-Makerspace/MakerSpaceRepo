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

## Code that does not know the new structure

A deploy recreates `web` and `worker` together and the new `web` migrates as it starts, so a worker can run beside a migration, and the previous image put back afterwards runs on the new structure ("Releasing to production" in `doc/maintenance.md`). Active Record remembers the columns it saw, so code that still knows a removed or renamed column fails.

The gem `strong_migrations` (`config/initializers/strong_migrations.rb`) stops the structure changes that do this, such as removing or renaming a column, and a check of ours there stops `drop_table` and `drop_schema`. It looks at what a migration does to the structure, never at stored rows.

To remove a column:

1. Stop using it: `self.ignored_columns += ["name"]` in the model. Active Record then leaves it out of every INSERT, so if it is `NOT NULL` without a default, make it nullable or give it a default in the same release (`change_column_null`, `change_column_default`; a boolean gets a default), or every INSERT fails. Deploy.
2. In a later release, remove it inside `safety_assured { ... }` and keep the `ignored_columns` line: the new worker starts beside the `web` that is still migrating.
3. In the release after that, take the line out.

To rename one, add the new column and write both. Once only that code runs, copy the old values; then move the reads; then remove the old column as above.

- `safety_assured { ... }` lets a step through. Say why in a comment beside it and in the pull request. Keep the block to that step: nothing inside it is checked.
- `safety_assured` is about the code only: removing a column or a table that holds data still needs the maintainers' approval for that case.

What the gem does not catch, so the review has to:

- SQL given to `execute` that removes, renames or retypes something the old code uses;
- a new `NOT NULL`, check constraint, foreign key or unique index that refuses what the previous code writes;
- a `down`: only what goes up is checked.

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
