# Maintenance

This document will outline best practices for performing server maintenance in several scenarios including full host migrations, site-breaking bugs and more.

## Introduction

In this guide we'll go over different scenarios, useful commands and procedures to follow in the event of the website should need to be inaccessible for a period of time. We can broadly break this down into 2 overarching categories, unplanned and planned.

## Tools

Whether the maintenance is planned or not, there are several tools at our disposal to facilitate an easy recovery. First if the website will be inaccessible it is preferable to have our own branding on the "Server Down" messaging than say Cloudflare. This signals we are aware the server is down and do not need to be informed. The app has no built-in maintenance mode, and the deploy workflow does not provide one. The way to show a branded "Server Down" page is Cloudflare Pages, which does not depend on the server being reachable.

Direct the cname record for MakerRepo to makerepo-is-down.pages.dev for a server-less static down page.

## Unplanned

Unplanned maintenance only occurs in a situation it is absolutely necessary for the website to be inaccessible and ideally for the shortest period of time. Some times unplanned maintenance should be considered:

- Core functionality of the site is broken
- Public facing functionality that a normal user could be expect to use is broken
- A major vulnerability is discovered

In the case of unplanned maintenance:

- [ ] Identity the issue and it's scope
- [ ] Communicate the issue to management and your proposed solution
- [ ] If the issue is severe and requires immediate correct you can use your judgement to begin correction without approval
- [ ] Based on whether the server will be offline, put up the appropriate maintenance page.
  - In general, code issues do not require a restart of the server because of our CD pipeline.
- [ ] Use the script in the home folder of the deploy user to create a backup of the database.
- [ ] Implement your solution
- [ ] Verify it's implementation via direct access to MakerRepo through the Server IP's instead of URL.
- [ ] Communicate the fix and any effects it might have, for example if you had to rollback the database.

## Planned

Planned Maintenance should be conducted when feasible outside of business hours with a healthy margin to fix before operations resume (ie a Saturday.) Planned server maintenance generally only happens during upgrades or migrations due to non-urgent matters so we have the luxury of picking our time.

Here are some things to keep in mind:

- Confirm with stakeholders time of planned maintenance beforehand
- Create an announcement visible to all users, even non-signed in, at least 24 hours in advance warning of the maintenance.
- Based on whether the server will be available for the duration of the period, select the appropriate maintenance page.
- Ensure you have the appropriate backups (DB, system images)
- In the case of a migration, have both servers running simultaneously only after DNS points to the new server and functionality has been verified should you shutdown the old server.

## Rails environment of the Docker image

The image is built with `RAILS_ENV=staging` as its default (`Dockerfile`), and Puma also falls back to staging (`config/puma.rb`). Production runs as production only because `docker-compose.production.yml` sets `RAILS_ENV: production` on the `web` and `worker` services; `docker-compose.staging.yml` sets `RAILS_ENV: staging`. The assets are precompiled under the default, which is fine: the Vite build does not depend on the environment.

Run one-off production commands through the compose file, so they get its environment (`docker compose -f docker-compose.production.yml exec web bin/rails ...` in the running container, or `docker compose -f docker-compose.production.yml run --rm web bin/rails ...` for a new one). A container started any other way, for example with a bare `docker run` of the image, runs as staging (staging mail hosts and settings, debug logging) unless it is given the environment explicitly: `docker run -e RAILS_ENV=production ...`, along with the database and secret settings the compose file provides.

### Staging mail goes to one inbox

Staging runs on a copy of production data, so its accounts belong to real people. In the staging environment every mail is sent to one address instead of its recipients: `credentials.staging.mail_redirect_to` or, when that is blank, the `STAGING_MAIL_REDIRECT_TO` environment variable (`StagingMailRedirect`, registered in `config/initializers/staging_mail_redirect.rb`). The subject starts with `[staging, for <the recipients it was meant for>]` and the same list is in the `X-Original-To` header, so the mail can still be checked. Reply-To is moved to `X-Original-Reply-To`, so a reply from that inbox cannot reach a member either. When both are unset or blank, staging sends no mail at all and logs `[StagingMailRedirect] mail not sent`. Prefer the credential: set `mail_redirect_to` under `staging:` in the encrypted credentials (`bin/rails credentials:edit`) to a shared team inbox, then redeploy staging. The variable still works, set in the staging server's `.env.staging` (read by `docker-compose.staging.yml`) followed by recreating `web` and `worker`; the credential wins when both are set. Production and the other environments deliver as addressed and ignore both.

## Releasing to production

A push to `master` builds the image, and the deploy workflow then runs `docker compose -f docker-compose.production.yml pull` and `up -d --remove-orphans` on the server. That recreates `web` and `worker` at the same time; the worker does not need to be stopped first. The new `web` runs `bin/rails db:prepare` before Puma starts (`bin/docker-entrypoint`, under `set -e`). If a migration raises, the new `web` exits and restarts in a loop, and since the old `web` has already been stopped the site stays down until the data is fixed and the deploy runs again, or the old image is put back. Every migration below that "stops with a message" therefore stops the whole site on production, so check its data first.

### Before merging to master

- [ ] Take a fresh database backup right before the deploy (the script in the deploy user's home folder), and keep it until the release has run for a few days. Some changes cannot be undone by redeploying the old image (see "Rollback limits" below), so this backup is the way back.
- [ ] Close any Rails console left open on the server. An open transaction makes the concurrent index builds wait.
- [ ] Run these read-only queries in a database console on production. Each must return 0 rows (or a count of 0), except where a comment says otherwise. A non-zero answer means the matching migration will stop on boot: settle those rows first, as its section below says.

```sql
SELECT count(*) FROM locker_rentals WHERE preferred_locker <> '';
SELECT user_id, announcement_id FROM announcement_dismisses GROUP BY 1,2 HAVING count(*)>1;
SELECT user_id, program_type FROM programs GROUP BY 1,2 HAVING count(*)>1;
SELECT user_id, volunteer_task_id, date_of_task, total_time FROM volunteer_hours WHERE approval IS NULL GROUP BY 1,2,3,4 HAVING count(*)>1;
SELECT user_id, title FROM repositories GROUP BY 1,2 HAVING count(*)>1;
SELECT program, level, faculty FROM (SELECT DISTINCT program, level, faculty, department FROM uni_programs) d GROUP BY 1,2,3 HAVING count(*)>1;
SELECT volunteer_task_id, user_id, array_agg(id) FROM volunteer_task_joins WHERE active GROUP BY 1,2 HAVING count(*)>1;  -- only the known pair 301, 302
SELECT user_id, space_id FROM staff_spaces GROUP BY 1,2 HAVING count(*)>1;
SELECT count(*) FROM design_days;                -- at most 1
SELECT name, array_agg(id) FROM locker_options GROUP BY 1 HAVING count(*)>1;
SELECT count(*) FROM printer_sessions WHERE printer_id IS NULL;
SELECT lower(name), array_agg(id) FROM spaces GROUP BY 1 HAVING count(*)>1;
SELECT count(*) FROM space_manager_joins WHERE user_id IS NULL OR space_id IS NULL;
SELECT job_task_quote_id, job_option_id FROM job_task_quote_options GROUP BY 1,2 HAVING count(*)>1;
SELECT count(*) FROM job_task_quotes WHERE price IS NULL;
SELECT b.id FROM sub_space_bookings b WHERE (SELECT count(*) FROM sub_space_booking_statuses s WHERE s.sub_space_booking_id = b.id) <> 1 OR NOT EXISTS (SELECT 1 FROM sub_space_booking_statuses s WHERE s.id = b.sub_space_booking_status_id AND s.sub_space_booking_id = b.id AND s.booking_status_id IS NOT NULL);  -- bookings without exactly one status row linked both ways
SELECT b.id, s.name FROM sub_space_bookings b LEFT JOIN booking_statuses s ON s.id = b.booking_status_id WHERE s.name IS NULL OR s.name NOT IN ('Pending', 'Approved', 'Declined');  -- bookings the status column cannot be copied for
SELECT max(version) FROM schema_migrations;      -- expected to be 20261106200000; confirm before the merge
```

- [ ] Run the read-only lists and read them: `bin/rails memberships:pending_duplicates`, `bundle exec rake volunteer_awards:duplicates` and `Membership.stale_pending.count` in a console (see "Pending membership duplicates" and the `membership_expiry` note under "Scheduled tasks"; the count is for the record only while the job is held).
- [ ] Check that every staff account (and every shared kiosk account) is assigned to the spaces it works in (Admin > Users > staff spaces). From this release staff can only switch to and work in their assigned spaces, and a saved space they are not assigned to is no longer used.
- [ ] Release the staff app version that sends an `Idempotency-Key` header on the same day (see "Deploy step: API idempotency keys").
- [ ] Payments: the backup above is the only manual step before the deploy. The payment migrations of this release (`20261115170000`, `20261116140000`) change no row.

### During and right after the deploy

- [ ] Check that `web` came up (`docker compose -f docker-compose.production.yml ps`, and `logs web` for the migration output). The migrations of this release take under a minute on a copy of a recent backup.
- [ ] Reload the staff dashboards that were open before the deploy (also on kiosks and shared screens). Their live table updates use a stream name that now includes the language, so an open page stops getting updates until it is reloaded.
- [ ] In the first hour, check the worker logs (`docker compose -f docker-compose.production.yml logs worker`) and the failed jobs in the queue dashboard (`/solid_queue`). The worker is recreated alongside `web`, so a scheduled job can run once before the migrations have finished and fail. Check that such a failure does not repeat after `web` is up.
- [ ] Check that `membership_expiry` is not loaded after the deploy: `SolidQueue::RecurringTask.where(key: "membership_expiry").exists?` in a console is false. The job is held in this release (see the `membership_expiry` note under "Scheduled tasks"), so no pending membership checkout is closed by it.
- [ ] Create a training session and change space from the staff app.
- [ ] Check that the cache database was created and is used (see "Deploy step: own cache database").
- [ ] Send a help request and check that the team mail arrives and the GitHub issue opens; `Help.unfinished.count` is 0 a few minutes later (see "Help requests").
- [ ] Payments, in the Shopify admin of the production and the staging store: register the **Order cancellation** webhook (`orders/cancelled`) and confirm that `orders/paid` and `orders/fulfilled` are registered too (see "Deploy step: Shopify cancelled-order webhook"). Until it is registered, cash payments voided in Shopify are never received.
- [ ] Payments, in the Shopify admin of the production and the staging store (Settings > Notifications > Webhooks): confirm that the `orders/paid`, `orders/fulfilled` and `orders/cancelled` webhooks are each registered, point at this environment's `/custom_webhooks/...` address and are active. Shopify removes a subscription after its deliveries keep failing for about 48 hours, and production had no route for `orders/fulfilled` before this release, so that one may have been removed: production holds no stored `orders/fulfilled` order at all. Register any that is missing again.
- [ ] Payments, read only, after the first real locker order paid after the deploy: confirm that its stored body carries the checkout tag of the draft it was paid through (`makerepo_checkout_<id>` on production, `makerepo_staging_checkout_<id>` on staging), beside `makerepo_locker` and `locker_rental:<id>`. A locker payment finds the checkout it was paid through from that tag, since the order body Shopify sends names no draft. List the latest stored paid and fulfilled orders with their tags:

  ```
  docker exec makerrepo-web-1 bin/rails runner 'ProcessedOrder.where(topic: %w[orders/paid orders/fulfilled]).order(created_at: :desc).limit(20).each { |o| puts [o.id, o.topic, o.created_at.to_date, o.payload["tags"]].inspect }'
  ```

  If a locker order shows no checkout tag, tell the maintainers: until it is fixed, a payment through a voided checkout is applied instead of held.

- [ ] Payments, read only: run the listing of cancellations stored before reversals were applied (the SQL in "Deploy step: Shopify cancelled-order webhook"). It is expected to be empty; staff act on any row within 90 days (see "Stored order payload purge").
- [ ] Payments, read only: list the locker checkouts voided before voided drafts were queued for removal, and keep the list for the maintainers: `SELECT id, reference_id, provider_id FROM payment_checkouts WHERE status = 'void' AND provider_id IS NOT NULL AND cleanup_status IS NULL;`.
- [ ] Payments, read only (owner check, on staging as well as production): list the open checkouts of a stored draft whose rental does not await payment (and is not active with a payment time). An earlier version of the records check recorded such drafts as open; the check now reports them as `open_checkout_not_awaiting`. Expected empty on production, which never ran that version; staging may have some. `SELECT c.id, c.reference_id, c.provider_id FROM payment_checkouts c JOIN locker_rentals r ON r.id = c.reference_id AND r.shopify_draft_order_id = c.provider_id WHERE c.reference_type = 'LockerRental' AND c.status = 'open' AND NOT (r.state = 'await_payment' OR (r.state = 'active' AND r.paid_at IS NOT NULL));`. The app never voids these rows on its own: voiding them (and queueing their drafts for removal) is a data write, and the maintainers decide it.
- [ ] Payments, the day after the deploy: read the first `locker payment records differ: <check>` reports of `locker_payment_records_check` in the error tracker (see "Deploy step: payments checkout records and ledger"), in particular `reversal_differs` and `checkout_status_unclear`, and check that `locker_voided_draft_cleanup` then removes the drafts the check queued (the queue query in the same section).
- [ ] Payments: run `bin/rails lockers:untagged_drafts` (a dry run that changes nothing), have the maintainers approve its list, and only then run `bin/rails "lockers:untagged_drafts[apply]"` (see "Scheduled tasks").

- [ ] Once only the new `web` and `worker` run, run `bin/rails bookings:status_check` in `web`, and settle any booking it lists with `[apply]` (see "Deploy step: booking status as a string").

### Rollback limits

Redeploying the previous image does not undo the migrations, and once some new data has been written the old code cannot read it. Do not roll the code back past this release after any of these has happened; fix forward instead, or restore the backup taken before the deploy:

- a key request has been denied (status 3, which older code does not know; see "Deploy step: key request denial reason");
- the repeat-rule migration has run: older code cannot read the Toronto form of a rule (see "Repeat rules stored in Toronto time");
- a volunteer has left a task, or staff removed someone, with the new code: the join state and its actor exist nowhere else, and older code does not keep the state up to date (see "Deploy step: volunteer task join state");
- a booking access request has been declined or revoked: older code reads only `approved`, so it shows those requests as pending again (see "Deploy step: booking access request status").

Before going back to an earlier version, let the queued mails finish: it cannot build the mails queued by this one.

The booking status column is not such a limit: older code reads `booking_status_id`, which this release keeps up to date, and the column's default lets it keep creating bookings. Run `bookings:status_check` (and `[apply]` if it lists any) once the new code is back (see "Deploy step: booking status as a string").

Rolling a migration back by hand (`db:migrate:down`) is possible for most of them, but several refuse once the new data exists, as their sections say, and a `change` migration that adds columns or tables drops their data on the way down. Export the data first.

## Continuous integration

The workflow `.github/workflows/main.yml` runs the RSpec suite as four shards on four runners, so each shard stays well inside its 15-minute limit:

- `test-plan` picks the per-file runtime log saved by an earlier run (or an empty one) and hands the same copy to every shard.
- `test (shard N/4)` runs `CI=1 COVERAGE=1 SPEC_SHARD=N/4 bin/parallel_rspec`. `.github/scripts/spec-shard.rb` splits the spec files by recorded runtime, or by file size when the log is missing or too small, and stops with an error unless every spec file is in exactly one shard. Inside a shard, the files run one process per core as before. A failing shard does not stop the others.
- `coverage` merges the four shards' SimpleCov results with `bin/coverage_collate` into the `coverage` artifact and writes the totals to the run summary. It also merges the four runtime logs (`.github/scripts/runtime-log-merge.rb`) and saves them for the next run. It fails when a shard's results are missing, and, when every shard passed, when fewer lines or branches are covered than `FLOOR` in `bin/coverage_collate` says; the `coverage` artifact shows which. A change that raises coverage may raise the floor with it, together with the numbers in `spec/config/coverage_floor_spec.rb`.
- The image builds, and so the deploys, run only when all four shards and the coverage job passed.

No CI job needs the credentials key: the test environment uses the made-up credentials in `config/test_credentials.rb`.

The accessibility reports and failure screenshots are uploaded per shard (`axe-report-shard-N`, `capybara-failures-shard-N`). To run one shard locally, use `SPEC_SHARD=2/4 bin/parallel_rspec`; without `SPEC_SHARD` the script runs the whole suite as before. The status checks are named `test (shard 1/4)` to `test (shard 4/4)` and `coverage`; a branch rule that requires a check named `test` has to list these instead.

`yarn dup:js` runs jscpd on the scripts in `app/javascript` and `app/components` with the settings in `.jscpd.json`, and the `js` CI job fails when it finds a copied block (at least 50 tokens and 5 lines). Share the block: a function in `app/javascript/src`, or a Stimulus controller. For two blocks that look alike and must stay apart, put `// jscpd:ignore-start` and `// jscpd:ignore-end` around one of them, with the reason. `bin/dup-ruby` runs flay on `app` and `lib` (pass paths or flay options, such as `-d` for diffs, to change that); it is a local report, not a CI check.

`scripts/security_audit.sh` runs the same security checks as CI (Brakeman, bundle-audit, ruby-audit) and lists outdated gems; run it inside the devcontainer before opening a pull request.

### Ruby lint

`bin/ruby-lint` runs RuboCop on the repository (about 7 seconds; not on the scripts in `bin`, which rubocop-rails leaves out) and fails on new offences only. CI runs it in the `erb-lint` job, which the deploy jobs wait for. The offences the code already had are in `config/ruby-lint-baseline.txt`, as a count per file and cop; a count may fall but not rise. A method over a cyclomatic complexity of 7 is listed by name with its complexity as the count, so it may not grow, and a new one fails. (Methods of one name in a file are told apart only by rank, so two of them changed together can hide each other.)

- A failure prints the file, the cop, and the count in the baseline and now (`2 -> 3`). `bundle exec rubocop <file>` shows where.
- Fix the new offence. Where the cop is wrong for that line, use an inline `rubocop:disable` with the reason.
- After fixing old offences or renaming a file, run `bin/ruby-lint --update` and commit the baseline. Never use it to accept a new offence.
- A RuboCop update does not turn on the cops it adds (`NewCops: disable` in `.rubocop.yml`). A cop that got stricter can still report more on old code; update the baseline in the same pull request as the version.

### Stylesheet lint

`yarn lint:css` runs stylelint over the stylesheets in `app/javascript` and `app/components` (`.scss` and `.css`, read with the `postcss-scss` parser, with the `stylelint-scss` plugin for the Sass-aware rules). The `js` CI job runs it after `yarn lint:js`. The rules are in `stylelint.config.mjs`, written out there rather than taken from a shared config. They catch mistakes only: unknown properties, values, functions, units and at-rules, invalid hex colours, duplicate properties, selectors, variables and mixins, shorthands that override earlier longhands, deprecated properties and keywords, selectors that lose to an earlier, more specific one. They do not enforce style or ordering, and they do not count hex colours or `!important`; `spec/config/style_ratchet_spec.rb` does that.

Cases that existed when a rule was turned on are recorded, as a count per file and rule, in `stylelint-suppressions.json` (stylelint's suppressions feature, which it marks experimental and announces with a warning on every run). A file may keep up to its recorded count; one more case of that rule in that file and every case of it there is reported, so new cases fail. Fixing a recorded case can change how pages look. A fix either shows that it changes nothing, by compiling the stylesheets before and after (for example `sass --load-path=node_modules` on each entrypoint) and explaining every difference in the compiled CSS, or comes with before and after screenshots. Do not use `stylelint --fix` on recorded cases, because it can change how pages look.

When a recorded case is fixed, stylelint itself still passes and leaves the file as it is (ESLint, by contrast, fails on suppressions that no longer occur). The CI step runs `yarn lint:css:prune` after `yarn lint:css` passes and fails when `stylelint-suppressions.json` changes. So a fix commits the lowered counts:

1. Fix the case and run `yarn lint:css`; it must pass.
2. Run `yarn lint:css:prune` and commit the rewritten `stylelint-suppressions.json` with the fix.

`yarn lint:css:prune` is `stylelint --suppress`: it records every problem it finds. Once `yarn lint:css` passes, that only lowers counts. Run while `yarn lint:css` fails, it would record the new cases as well, so never use it to make a failing lint pass. The file is in `.prettierignore` because stylelint writes it.

`no-invalid-position-at-import-rule` stays off until the stylesheets move from Sass `@import` to `@use`; the config says why.

### JavaScript coverage

`yarn test:js:coverage` runs the Vitest unit tests under `spec/javascript` with Istanbul coverage of `app/javascript` and fails when lines, branches, functions or statements fall below the thresholds in `vitest.config.ts`. The `js` CI job runs it. The report (text summary, JSON summary, HTML) is written to `coverage/js`, which is git-ignored. Code reached only by the browser system specs is not counted. A change that raises coverage raises the thresholds to the new floor in the same commit.

### TypeScript

The scripts under `app/javascript` are moving from JavaScript to TypeScript one file at a time; both load side by side. Vite, Vitest and Stryker read `.ts` themselves. The tests under `spec/javascript` stay JavaScript.

- `yarn typecheck:js` checks every `.ts` file with `strict` on and allows no error there (`tsconfig.strict.json`). The JavaScript files are checked as before, against `config/js-typecheck-baseline.txt`. A file leaves the baseline when it is renamed: fix its errors, then run `bin/js-typecheck --update`.
- ESLint cannot read types without a parser the app does not have, so `eslint.config.mjs` blanks them out with Node's `stripTypeScriptTypes` first (Node prints that the function is experimental). Lines and columns stay as written. Autofix does not work on `.ts` files. Syntax that needs compiling (`enum`, `namespace` with code, constructor parameter properties) is refused, by ESLint and by `tsc` (`erasableSyntaxOnly`).
- Import a type with `import type`. A field with no value is written with `declare` (`declare readonly nameTarget: HTMLInputElement;`): without it the class makes its own field, which hides what Stimulus defines for a target or a value.
- A `.ts` controller extends `Controller` and declares its targets and values.
- The binder `oncePerElement` returns takes what its callback takes: give the callback's parameter its type, and type whatever is passed to the binder to match (`querySelector<HTMLInputElement>(…)`).
- No `any`. A suppressed error is `// @ts-expect-error` followed by the reason (`spec/config/typescript_spec.rb`).
- Names a script's tag or an inline view script puts on the page are declared in `app/javascript/types/globals.d.ts`, packages without types in `app/javascript/types/vendor.d.ts`, events and elements that a package's own types leave out in `app/javascript/types/library_events.d.ts`.
- Views and layouts load an entrypoint with `entry_script_tag 'name'`, which finds `name.ts` or `name.js`. An `import` needs no change when the imported file is renamed: Vite and `tsc` find `name.ts` for `./name.js` too.

### A stopped migration

The gem `strong_migrations` (`config/initializers/strong_migrations.rb`) stops a migration that code still running or put back would not survive (a removed or renamed column, for one), with `StrongMigrations::UnsafeMigration` and a message that says what to do instead. It checks the migrations newer than `start_after` in that file, when they go up. It sets no lock or statement timeout.

- It shows on a developer's machine (`db:migrate`) and on the pull request (the `schema` job below, which is not a required check), so look there before merging. On a deploy it is a migration that raises: the new `web` restarts in a loop and the site is down (see "Releasing to production"). Put the old image back, then fix the migration.
- Removing or renaming a column takes more than one release, and `safety_assured` needs its reason: see "Code that does not know the new structure" in `doc/agents/data-safety.md`, which also lists what is not caught.
- On a deploy that runs a migration, `web` may log `[strong_migrations] DANGER: No lock timeout set`. It is only a notice: no session-wide lock timeout is set; a migration that caps its own waits still shows it.

### Schema checks

Two checks look at the database's structure. Neither looks at stored rows: what a migration does to data is still rehearsed on a copy of a backup.

**Schema drift** (`bin/schema-drift`, the `schema` job). Are the schema files what the migrations give? It loads the schema file of the merge base with the branch the pull request goes into, runs the migrations the branch adds one by one (up, down and up again) and compares the result with the branch's schema file. It covers `db/schema.rb` and the queue, cable and cache schemas. The job runs on every pull request and ends at once when nothing under `db/` changed; on the release pull request from `staging` to `master` it rehearses the structure of the release. No other job waits for it, and it is not a required check unless the maintainers set it on GitHub.

- To run it, in the devcontainer: `bin/schema-drift` (against `origin/staging`), or `bin/schema-drift origin/master`. Uncommitted and new files count. It exits 0 or 1. It runs in the test environment (also from a development shell; it refuses where `RAILS_ENV` is `staging` or `production`), works on scratch databases of its own on that server and drops them when it ends.
- A diff under "not what the base's schema and the new migrations give": `-` lines are in the schema file, `+` lines are what the migrations give. Something was edited in the file by hand, or dumped from a database that held more than the migrations make: add the missing migration, or run the migrations on a database at the base and commit that dump. A change of structure with no migration (a gem upgrade that rewrites `db/cache_schema.rb`) needs a migration too.
- "does not roll back" names the migration whose `down` leaves something behind.
- A `down` that does not undo its `up` on purpose has a line, its version and the reason, in `config/schema_drift_down.yml`, under one of two kinds. `down_refuses`: it raises `ActiveRecord::IrreversibleMigration` with a message. `down_keeps_structure`: it ends well and leaves what `up` made (a validated key, a record table of old values); the check then only asks that `down` does not raise and that `up` runs again and gives the same. Never drop a record table to pass the check. A line that a new migration does not need fails. Keep a line until its migration is on `master`: the release pull request needs it too. A `down` that refuses only while some rows exist needs no line, because the scratch databases are empty.
- A migration of the base that was changed or deleted is noted without failing: a database that already ran it does not run it again. One renamed to a new version counts as deleted and added: the note says so, its `up` runs on the base's schema that already has its changes (and fails unless it can run twice), and production would run it again the same way. Keep the old file name.
- Schemas outside `public` are not compared. The `archive` schema, where migrations keep records of old values, is made on the scratch database so they can write to it.
- A run that is killed outright, or interrupted again while it cleans up, leaves its databases on the server; one that fails does not. Find them with `SELECT datname FROM pg_database WHERE datname ~ '_drift_[0-9a-f]{16}$';` (each starts with the name of the test database the run used) and remove each with `DROP DATABASE <name>;`, when no check, spec of the check or mutation run is going in any checkout on that server. Do not run the check beside its own spec in one checkout: the spec drops what it finds under the same name.
- Not compared: the order of the columns in a table (`add_column` appends; the diff shows a real difference in the order of the file), and the two spellings PostgreSQL gives some check constraints before and after a schema file is loaded.

**Schema rules** (`spec/config/schema_rules_spec.rb`, part of the RSpec suite). Rules every table follows, read from PostgreSQL's catalog: a primary key; an index on every foreign key; a foreign key for every integer `_id` column that is not polymorphic; no foreign key column narrower than its key; no index that another one makes needless; nothing left `NOT VALID` or invalid; booleans, `created_at` and `updated_at` `NOT NULL` (no other time column is checked); no float columns; a two-column link table holds each pair once.

- A failure names the table and column or index and says what to do. Fix the new case. Where the rule is wrong for it, add a line with the reason to `spec/config/schema_rules.yml`; that is an edited check, so say so in the pull request.
- A fix removes its line in the same change: the spec also fails for a line that no longer matches anything, so the list only gets shorter.

### Mutation testing

Mutation testing measures whether the specs pin behaviour. The tool changes the code one small step at a time (drops a call, flips a condition, swaps a value) and runs the specs against each change, called a mutant. A mutant the specs catch is killed. A mutant that survives means the code can change in that way and every spec still passes: either a spec is missing, or the changed code was redundant. The score is killed mutants over all mutants. Both tools run locally; on pull requests CI also runs mutant on the Ruby methods the pull request changes (see "Mutation testing in CI" below). Stryker is not run in CI.

- Ruby uses `mutant` (`mutant-rspec`, run under its free open-source usage; the repository is public). `bin/quality-mutant 'Repository::Hideable#hide!'` mutates one method; a class or module name (`bin/quality-mutant Repository::Hideable`) mutates all its methods; `bin/quality-mutant --since staging Repository` mutates only those of `Repository`'s methods that changed since a git ref (`--since` narrows the subjects given: with none it selects nothing). For all the methods a branch changes, use `bin/mutant-changed` (below). It runs in the test environment with `CI=1` on the checkout's own test database (`config/test_db_suffix`, set up by `.wtenv` in a worktree), with two workers (`MUTANT_JOBS` changes that). For each subject mutant runs only the example groups whose description starts with the subject's class, so name the constant the specs describe. A subject with no matching group is reported with zero selected tests. The settings are in `config/mutant.yml`; the result cache is `.mutant/` (git-ignored). `bundle exec mutant session subject '<subject>'` prints every surviving mutant of the last run as a diff.
- JavaScript uses Stryker with the Vitest unit tests (`stryker.config.json`). `bin/quality-stryker app/javascript/src/range_source.js` mutates one file (globs work), and `bin/quality-stryker --since staging` the JavaScript files changed since a ref. Only code the unit tests under `spec/javascript` reach can be killed; code reached only by the browser system specs shows as not covered. The report is `tmp/stryker/mutation.json`. `STRYKER_CONCURRENCY` sets the workers (default 2).
- `--since` compares with the history of the ref, so it needs a checkout that has the merge base (the CI job checks out with `fetch-depth: 0`); a shallow clone has none and the command fails.
- Both quality scripts exit non-zero when any mutant survives, which is normal for existing code.
- `stryker.config.json` sets `tsconfigFile` to a file that does not exist on purpose. Stryker rewrites the project's `tsconfig.json` for its sandbox with the old TypeScript API, which TypeScript 7 does not have, and no option turns that step off. Pointing it at a missing file skips the rewrite. Remove the line once Stryker supports TypeScript 7.
- mutant runs each worker on its own test database (`config/mutant_hooks.rb`): worker 0 on the usual one, worker 1 on the same name ending in `2`, as `parallel_tests` does. Those databases come from `RAILS_ENV=test bundle exec rake parallel:setup` (one per CPU by default); with more `MUTANT_JOBS` than that, create that many with `RAILS_ENV=test bundle exec rake "parallel:setup[8]"`. The task reloads the schema into every test database of the checkout, so never run it while specs or mutant use them. Before every mutation the same hook deletes any committed rows an earlier mutation left in the worker's database (the specs refuse to start on a non-empty one, which would otherwise make every later mutation on that worker count as alive without running a spec) and appends one line with the tables and the mutation about to run to `tmp/mutant_cleared_rows.log`. The rows were left by the mutation that ran before it on the same worker (or by an interrupted run); that mutation was killed in its own run, so it is not a surviving mutant, but it is worth a look. It only acts on a database whose name contains `_test`.
- Scope every run to the files you changed. Cost grows with mutants times the specs selected: a 10-line method took about 70 seconds with two workers (69 mutants, 12 specs), and a 34-line JavaScript file about 35 seconds. A whole class can take many minutes, and a run over `app` as a whole is not practical. Do not run it next to a full suite run on a small machine.
- Each mutant runs only its selected tests, never the whole suite. mutant picks them per subject by expression: the examples tagged for that method, or, when none are, for its class or namespace. A nightly run would mean every subject in the scope, each with its own selected tests, not one pass of the whole suite per mutant.
- Stryker uses the Vitest unit tests under `spec/javascript` only. The browser system specs are not used, so JavaScript that only they reach shows as not covered.
- Tagging convention for request and system specs. An example group described by a class (`RSpec.describe Repository`) is selected by that name. One described with text (`RSpec.describe "Repositories", type: :request`) is selected for nothing until it carries `mutant_expression:` metadata, a string or an array of strings. `mutant_expression: "RepositoriesController*"` counts the group for every method of that controller that has no more specific tests. A tag on a nested `describe`, such as `describe "DELETE destroy", mutant_expression: "RepositoriesController#destroy"`, counts for that method. mutant stops at the most specific level that has any tests: once a method has tests of its own (a controller spec with `describe "#destroy"`, or a tagged request describe), the class-level tags are not used for it. So tag request specs per action, and keep the class tag on the file as the fallback. Tags change no behaviour. `bin/mutant-untagged` lists the request and system spec files with no tag at all; it is a report and always exits 0. The request specs are tagged except files that sweep many controllers (accessibility, CSRF, error messages, French admin pages, the route crawler) or test no single controller (CORS, the rate limit store, an empty group); `bin/mutant-untagged` lists them. System specs are tagged only where no request or controller spec covers the Ruby code they reach; the others test browser behaviour or repeat what request specs cover, and stay on the `bin/mutant-untagged` list.
- System specs do run under mutant (the Selenium browser starts inside each worker), but slowly: `Admin::DeletedRepositories::RestorationsController#create` took about 3 minutes for 77 mutants with one worker, against 40 seconds for `RepositoriesController#destroy` (51 mutants) with two, and several browsers at once need memory. Tag them only where no request spec covers the behaviour.
- To act on a survivor, write the spec that fails on the mutant, or remove the code if it does nothing. A survivor is not by itself a defect.

#### Mutation testing in CI

The `mutation` job of `.github/workflows/main.yml` runs `bin/mutant-changed origin/<base branch>` on every pull request (not on the `staging` to `master` release pull request). It mutates only the methods under `app/` and `lib/` (without `lib/tasks`) with a line changed since the merge base, and writes to the job summary: each method checked with its survivors, and, for a method with more survivors than its line in `config/mutant-baseline.txt`, the surviving changes as diffs.

- **The baseline** holds one `count<TAB>method` line per method with survivors, sorted, as the lint baselines do. A method may not have more survivors than its line, and a method without a line may have none. A renamed or moved method has no line under its new name: move the line with it. A mutant that ran past the 20 seconds counted as caught in the runs these counts came from, and their logs do not show where the unchanged code did too, so no line was left out for it and some may be lower than the truth.
- **It reports only.** Survivors do not turn the job red while `MUTATION_SURVIVORS_BLOCK` is `"false"` in the job; set it to `"true"` to make them fail it. The job is not a required check either way; the maintainers set those on GitHub.
- **It does fail** when the run proves nothing: mutant selected none of the changed methods or did not finish, the time limit was reached before any method finished, a worker's test database is missing, a mutant crashed its process, or the specs do not pass on the unchanged code. When no Ruby file under `app/` or `lib/` changed, or no changed line is in a method that can be mutated (a validation, a scope, a constant), it says so and passes.
- **Time limit.** After `MUTANT_TIME_LIMIT` minutes (30) mutant is stopped; the methods that finished are judged and the others are listed as not checked, without failing. A run in which none finished is not valid.
- **Slow specs.** mutant gives a mutant 20 seconds (`mutation: timeout` in `config/mutant.yml`) and counts one that runs longer as caught, whatever it changed. When the unchanged code itself takes longer, the method is listed as not checked: it is not compared with the baseline, `--update` leaves its line, and the job does not fail for it, since the specs may have been slow before the pull request. Tag the example groups that check the method with `mutant_expression:` (above), so that a mutant runs only those. A method checked for the first time that way may show survivors it always had: its line is missing or too low, so correct the line by hand and say so in the pull request.
- **Not mutated:** methods defined inside a block (a concern's `class_methods` or `included` block, `Data.define do`) or outside a class or module; they are listed in the summary. Code outside methods is never mutated. A view component's `call` methods are mutated like any other: `config/mutant_hooks.rb` compiles the component again after putting a mutant in, because ViewComponent renders a copy it made when it first compiled it.

To run it locally, in the devcontainer: `bin/mutant-changed origin/staging` (commit or stage new files first; it compares the working tree with the merge base). It needs the test databases of `bin/quality-mutant`, takes `MUTANT_JOBS` (2), `MUTANT_TIME_LIMIT` and `MUTATION_SURVIVORS_BLOCK`, and unlike CI exits 1 for survivors over the baseline unless the last one is `false`. `bundle exec mutant session subject '<method>'` then prints every survivor.

**Lowering the baseline.** When a method has fewer survivors than its line, the run says so. `bin/mutant-changed origin/staging --update` rewrites the lines of the methods that just ran and no others (a method left with none loses its line). It never raises a line or adds one: a method over its line keeps it as it was, and the exit status is that of a run without `--update`. For a method whose specs changed but whose code did not, run `bin/quality-mutant '<method>'` and lower the number in the file by hand.

**Equivalent mutants.** Some changes cannot alter what the code does, so no spec can fail on them (`to_s` on a value that is already a String, `fetch` for `[]` on a key that is always there). First try to write the code so that the change no longer exists; simpler code usually has fewer of them. If the code is right as it is, it stays in the count: add or raise the method's line in `config/mutant-baseline.txt` by hand, and say in the pull request which change it is and why no spec can tell. Never raise a line to hide a mutant that a spec could kill.

## Scheduled tasks

Scheduled tasks run in the `worker` container (`bundle exec rake solid_queue:start`), from `config/recurring.yml`, in the application time zone (Eastern). Apart from the year-of-study bump (see below), nothing is scheduled with cron any more. The file has a block shared by production and staging, plus a block for each: the monthly CDEL report is production only, and the Google Calendar catch-up sync is staging only. The shared block also downloads the linked outside calendars every ten minutes (`imported_calendar_refresh`, see "Imported calendar (ICS) cache"), and queues again, every 15 minutes, the Google Calendar pushes and removals of events that were never confirmed (rows of `google_calendar_pending_changes`; `GoogleCalendar::PendingChange.all` lists what is waiting, and rows that were resent five times stay there after a report, for staff to look at). The migration that creates that table only adds a table. A volunteer shadowing shift's Google event is created the same way (row action `shadow_push`, naming the shadowing hour): the shift is saved with its row, `GoogleCalendar::ShadowingPushJob` creates the event under the shift's stored id (an id Google already has counts as created), and an event that is not created is queued again by the same resend, up to five times, then reported. The migration that adds the shadowing hour to that table (nullable columns, a wider check, an index that also covers the new column) changes no existing row; rolling it back refuses to run while `shadow_push` rows are waiting, and deletes none. The shared block also queues again, every 15 minutes, the help requests that are not filed or mailed yet (`help_filing_sweep`; see "Help requests"). The Google Calendar push channel is kept live by `google_calendar_webhook`, every day at 3am (`GoogleCalendar::WebhookRegistrar.renew!`). Google issues each channel for 7 days; the task registers a new channel (stopping the old one and keeping its sync token) only when no channel has more than 3.5 days left (`GoogleCalendarChannel::RENEWAL_LEAD`), and otherwise changes nothing and does not call Google. So a channel is replaced by the 3am run on day 4 of its week, when it has 3 days left. If that run and the next are both missed (two days in a row), the run on day 6 still replaces it a day before it expires; only three missed runs in a row leave a gap. `bin/rails runner 'GoogleCalendar::WebhookRegistrar.register!'` replaces the live channel at once, however long it has left. If the `worker` container is not running, nothing is scheduled. Starting it again resumes the schedule; runs missed while it was down are not made up. Solid Queue records each tick once, so restarting the worker during a deploy does not run a task twice.

Development does not run this schedule: it uses the `:async` job adapter, which runs jobs on a thread in the process that queued them, and `config/recurring.yml` has no `development` block. The README ("Background jobs in development") says how to run Solid Queue locally.

Locker checkout drafts that no rental points at (an abandoned checkout, or a crash between creating the draft on Shopify and storing its id) are closed by the same hourly job as the job-order drafts, `job_order_draft_sweep` (`JobOrderDraftSweepJob` runs `JobOrder::DraftSweep`, then `LockerRental::DraftSweep`, then `Membership::DraftSweep`; each reports its own problems and one never stops the next). A locker draft now carries the tags `makerepo_locker` (with the environment prefix) and `locker_rental:<id>`. The sweep lists the open drafts with that environment's locker tag that are older than an hour and have exactly one marker, and under the rental's row lock keeps the draft a rental waiting for payment stores, and otherwise deletes it on Shopify (never one Shopify reports paid) and forgets the stored id if it was that draft. No rental row is deleted or changed otherwise. A draft with no marker (every locker draft made before this change) is never touched, so those older drafts stay open until staff close them in Shopify; there is no way to count them without asking Shopify. If more than 200 drafts would be deleted in one run, nothing is deleted and the run is reported (the same kill switch as job orders; `LockerRental::DraftSweep.run(max_deletes: n)` in a console lifts it once the database has been checked). The run is safe to repeat.

Membership checkout drafts that no pending membership stores (a timeout, or a failed save, after Shopify created the draft) are closed by the same hourly job. A membership draft carries the tags `makerepo_membership` (with the environment prefix) and `membership:<id>`. `Membership::DraftSweep` lists the open drafts with that environment's membership tag that are older than an hour and have exactly one marker, and under the membership's row lock keeps the draft a pending membership stores, otherwise deletes it on Shopify (never one Shopify reports paid, never one whose tags do not name that membership). No membership row is changed or deleted, and a stored draft id stays on its row. Drafts made before the marker was added have no marker and are never touched. More than 200 deletions in one run delete nothing and are reported (same kill switch as the other sweeps). By hand, in the `web` container: `bin/rails memberships:sweep_orphan_drafts` (`CONFIRM_MAX_DELETES=n` lifts the cap after the database has been checked). Exit codes: 0 resolved, 1 something unresolved (each printed to standard error as `not resolved: <line>`), 2 another sweep is running, 64 invalid `CONFIRM_MAX_DELETES`. The run is safe to repeat.

Old locker drafts made before the marker existed (open, with the environment's locker tag, no `locker_rental:` tag, that no rental awaiting payment stores and that are older than 24 hours) are listed by `bin/rails lockers:untagged_drafts`, run in the `web` container (`docker compose -f docker-compose.production.yml exec web bin/rails lockers:untagged_drafts`). With no argument it only lists (`would close: <draft id>` per draft) and changes nothing, calls nothing but a read of Shopify's open drafts, and has no cap. After the maintainers approve the list, `bin/rails "lockers:untagged_drafts[apply]"` closes exactly those drafts on Shopify (printing `closed: <draft id>` for each, as the audit trail; the check that no rental awaiting payment stores a draft is made again inside the transaction that deletes it, with every rental that stores it locked): a draft a rental awaiting payment stores (its invoice), a paid draft, a draft with a marker, and another environment's draft are never touched; a draft stored only by rentals that do not await payment (active, cancelled or back in review) is closed, since nobody may be asked to pay it, and those rentals keep their stored id; no rental row changes, more than 200 deletions in one run delete nothing (`CONFIRM_MAX_DELETES=n` lifts it after the database has been checked), and a second run changes nothing (a draft Shopify no longer has counts as cleared). Each unresolved draft or run problem (the cap included) is printed to standard error as `not resolved: <line>`, also when Ruby warnings are turned off (`RUBYOPT=-W0`). Exit codes: 0 resolved, 1 something unresolved, 2 another sweep is running.

`membership_expiry` (`MembershipExpiryJob`) is held: it is not in `config/recurring.yml`, so it does not run, and unpaid membership checkouts stay pending with their Shopify drafts open and payable. Its first run would close every pending checkout already stale in one go, with no cap, including the duplicate pending rows listed by `bin/rails memberships:pending_duplicates`, so it stays off until those duplicates have been closed (see "Pending membership duplicates"). What the job does when it runs: a pending membership with no checkout activity for `Membership::Expiry::STALE_AFTER` (7 days; the row's `updated_at`, which buying again also moves) has its Shopify draft order deleted and is marked `expired`; the row is kept. A membership whose draft is paid is never touched, and a Shopify error leaves the row pending for the next run (it is reported). The run is safe to repeat. To see what it would close: `Membership.stale_pending.count`. To turn it on, add the entry shown in the comment in `config/recurring.yml` (`class: MembershipExpiryJob`, `schedule: every day at 4am`) to the shared block and change the matching example in `spec/config/recurring_schedule_spec.rb`; the first run after that deploy closes everything stale at once. It can also be run once by hand in the `web` container: `bin/rails runner 'MembershipExpiryJob.perform_now'`.

Check that tasks ran, in a Rails console (`docker compose -f docker-compose.production.yml exec web bin/rails console`):

```ruby
SolidQueue::RecurringTask.pluck(:key, :schedule)             # what is loaded
SolidQueue::RecurringExecution.order(run_at: :desc).limit(20).pluck(:task_key, :run_at)  # recent ticks
SolidQueue::FailedExecution.order(created_at: :desc).limit(5).pluck(:error)               # failures
```

The same data is in the `solid_queue_recurring_executions` and `solid_queue_failed_executions` tables, and the worker's logs (`docker compose -f docker-compose.production.yml logs worker`) show each job. Finished jobs are cleared out regularly, so check the recurring executions or the data a task writes (for example `PopularHour.maximum(:updated_at)`).

Failed jobs are kept for 30 days. Every night at 3:45 `clear_solid_queue_failed_jobs` (`FailedJobCleanupJob`) discards the jobs whose failure is more than 30 days old, in batches of 500, the same way the discard button of the queue dashboard does (the job row and its failed execution are deleted). It logs one line per job class in the worker's log, for example `[FailedJobCleanupJob] Removed 3 CardTapJob failed more than 30 days ago`, and logs nothing when there was nothing to remove. Failures younger than 30 days stay in the dashboard to be retried or discarded, and a second run removes nothing. To keep an old failure for longer, retry it or copy its row (`SolidQueue::FailedExecution.find_by(job_id: id).attributes` with `SolidQueue::Job.find(id).attributes`) before the night it turns 30 days old.

### Error lookup by reference

When the app meets an unexpected error it shows the user a reference code: the first 8 characters of the request id (`X-Request-Id`), on the error page, in a flash message, or as `reference` in a JSON error. Admins can look that code up in the app, without Airbrake: Admin Area, General, Error lookup (`/admin/recorded_errors`). Enter the reference (spaces around it are ignored, and a full request id works too) to see the matching errors; with no reference the page lists the latest 50. The request id comes from the client's `X-Request-Id` header when it sends one, so two requests can share a reference and a lookup can show more than one row: check the time, path and user.

What is stored (`recorded_errors`, `RecordedError`): the reference and full request id, the error class, the first line of the error message (at most 200 characters), the controller and action (for example `static_pages#home` or `api/v1/sessions#show`; `middleware` when the request failed before any controller ran), the HTTP method, the path without its query string (at most 500 characters), the signed-in user if the request had already loaded it (the recorder never looks a user up; cleared if the user row is ever deleted; soft-deleted users stay linked), when it happened, and whether it was handled. Handled means the user saw a message and the page carried on (`report_unexpected`, including the `/api/v1` JSON 500); not handled means the user saw the error page. No request parameters or bodies, query strings, headers, cookies, IP addresses or emails are stored. An error message can still hold a value the code put in it; it is kept short and only its first line is kept.

What is recorded: only errors a user was shown a reference for. `ErrorReporting::RecordedErrorSubscriber` (`app/models/error_reporting/`, subscribed beside the Airbrake subscriber in `config/initializers/error_reporting.rb`) records the `Rails.error` reports of a request that carry a reference (`ErrorReporting#report_unexpected`) and the unhandled request errors Rails reports after rendering the error page. 404 and 422 answers are expected refusals and are not recorded, and neither are errors in jobs or models (no user was shown a reference for them; Airbrake and the logs still have them). Recording never changes the answer: if the write fails, the web log gets a warning `ErrorReporting::RecordedErrorSubscriber failed: <class>: <message>` and nothing else happens. A row written inside a transaction that is later rolled back goes with it. Recording is skipped when the error itself says the database cannot be reached (`ActiveRecord::ConnectionNotEstablished` and its subclasses, `ActiveRecord::ConnectionFailed`, `PG::ConnectionBad`, `PG::UnableToSend`, also as the cause of another error), and the write runs with a 500 ms statement timeout, so recording does not hold a request during a database outage. At most 60 errors are recorded a minute; each one over that is logged as `RecordedError limit of 60 a minute reached: <reference> not recorded` (the log and Airbrake still have it).

Retention: rows are kept 30 days. Every night at 3:20 `recorded_error_cleanup` (`RecordedErrorCleanupJob`, `RecordedError.purge_old!`) deletes the rows older than 30 days, in batches of 1000, and logs `[RecordedErrorCleanupJob] Purged <n> recorded errors` in the worker's log. A second run deletes nothing. Only this table is purged. To keep an error longer, copy its row (`RecordedError.with_reference("<reference>").map(&:attributes)`) before it turns 30 days old.

How to check it (read only): `SELECT count(*) FROM recorded_errors WHERE occurred_at < now() - interval '30 days';` is 0 after a run. To look up a reference in a console when the page is out of reach: `RecordedError.with_reference("<reference>").newest_first.to_a`. The log lines of the request are tagged with the request id, so `docker compose -f docker-compose.production.yml logs web | grep <reference>` finds them too.

Deploy step: the migration only creates the new, empty `recorded_errors` table; rolling it back drops the table and the errors recorded since.

### Stored order payload purge

Every day at 4am the recurring task `purge_processed_order_payloads` (`PurgeProcessedOrderPayloadsJob`, `ProcessedOrder.purge_payloads!`) blanks the payload (`payload = '{}'`, the order body Shopify sent, which holds customer data) of every stored Shopify order (`processed_orders`) applied more than 90 days ago (`ProcessedOrder::PAYLOAD_RETENTION`), in batches of 200 rows. Cancellations (`orders/cancelled`) are purged the same way.

What it keeps: the row itself, with its provider reference, topic, status, attempts, `applied_at` and `last_error`. The row is the idempotency key, so an order Shopify sends again is still skipped. Rows that are `received` or `failed` are never blanked (staff re-run a failed one from its payload), and a row already blank is skipped, so a second run changes nothing. Nothing is deleted.

What it ends: two checks read the payload, so they work only for 90 days after an order is applied. Staff act on a cancellation stored before reversals were applied (the listing in "Deploy step: Shopify cancelled-order webhook") within that window, and the records check reports `paid_draft_without_checkout` only while the order's payload is kept.

How to check it (read only): the worker's log has one line per run, `[PurgeProcessedOrderPayloadsJob] Blanked <n> payloads`; `SELECT count(*) FROM processed_orders WHERE status = 'applied' AND applied_at < now() - interval '90 days' AND payload <> '{}'::jsonb;` is 0 after a run; and `SELECT count(*) FROM processed_orders WHERE payload = '{}'::jsonb;` only grows. To run it once by hand in the `web` container: `bin/rails runner 'PurgeProcessedOrderPayloadsJob.perform_now'`.

### Deploy step: remove the moved tasks from the host crontab

The host crontab still has `docker compose exec -T web` lines for these tasks (the containers have no cron of their own). They have not taken effect since 2026-08-31; `/var/www/makerrepo/log/cron_log.log` shows why. In the same deploy, remove the lines for the moved tasks (`crontab -e`) rather than fixing them: after this ships they run in the `worker` container, and a crontab line that starts working would run the task a second time (the CDEL report mailed twice, the popular hours counted twice).

Tasks that moved: popular hours, active volunteers, clear printers, the CDEL report, the Google Calendar webhook registration, and the locker expiry notices if a line for them exists. The print order reminder is removed (task and mailer method), so delete its line too. The year-of-study tasks (`increment_year:increment_one_year` and `increment_year:fix`) are removed as well (see the next section), so delete the `increment_year` line too.

### Deploy step: year of study counted from a reference point

The release that adds `users.year_of_study_entered`, `year_of_study_set_on` and `year_of_study_set_by` (migration `20261114100000`) stops moving the year of study up in place. The app counts the current year from the year as entered and the day it was set: a student moves up one year on the first day of the month their account was created in (local time), every year after the year it was created, up to year 8, then becomes Alumni. `users.year_of_study` is kept as it is and is no longer moved up; a form save still writes it. Reports outside the app should read the current year from the read-only view `reporting_user_years` (`user_id`, `year_of_study`, `year_of_study_entered`, `year_of_study_set_on`, `year_of_study_set_by`).

- The migration copies `year_of_study` into `year_of_study_entered` and dates it from the last run of the old task that changed the account: 2026-08-01 for accounts with `active` true (the crontab lines stopped working after 2026-08-31, and the runs of September to November 2026 changed nothing), and the last run before the account was marked inactive (2023-02-20 to 2023-03-05) for the others. `year_of_study_set_by` records which rule set each row (`backfill_last_run`, `backfill_marked_inactive`; `entered` once a person sets the year). So the September to November 2026 moves the task missed are counted, and the accounts it stopped moving in 2023 move up again.
- Before the deploy, confirm in `/var/www/makerrepo/log/cron_log.log` that the task has not run since 2026-08-01. The migration stops, changing nothing, if the data shows a scheduled run after that day; then set `LAST_TASK_RUN` in the migration to the last run and rehearse again.
- In the same deploy, remove the `increment_year` line from the host crontab (`crontab -e`). Read it first with `crontab -l`. The task no longer exists, so a line left behind only fails.
- `down` drops the view and the three columns, which restores the table exactly.
- The view's SQL is `db/views/reporting_user_years_v01.sql`, managed by the `scenic` gem (`create_view` in the migration and in `db/schema.rb`, so `db:schema:load` builds it too). A change to the view is a new version file (`_v02.sql`) and an `update_view` migration; dropping or changing the type of a column the view reads needs the view dropped and recreated in the same migration.

The locker notices migration must run before the first 8:30am run of the locker expiry notices (`locker_expiry_notices`). It marks the rentals that expired long ago as already notified, so renters are not mailed about old expiries. Running the migrations as part of the deploy covers this.

Post-deploy step for this release (Google Calendar webhook): run `bin/rails runner 'GoogleCalendar::WebhookRegistrar.register!'` once, right after the deploy. Channels registered before this release have no token, and the webhook refuses their pushes (401) until they are re-registered; there is no grace period for them. The same applies whenever `secret_key_base` is rotated: every channel's token is derived from it, so every channel is refused until it is re-registered with the same command.

### Deploy step: key request denial reason

The release that adds `key_requests.denial_reason` (migration `20261110120000`) adds one nullable text column and changes no row. Key requests gain a fourth status, `denied`, stored as the integer 3; the existing statuses keep 0, 1 and 2. Code from before the release cannot read a denied request (it fails on the unknown status), so deploy `web` and `worker` together, as usual, and do not roll back to the old code once a request has been denied. Rolling the migration back refuses while any request is denied or has a stored reason, naming the counts; export those rows and clear them first.

### Deploy step: one price per quote option

The release that adds `index_job_task_quote_options_on_quote_and_option` (unique over job task quote and job option) needs no manual step; `web` runs the migration on boot. It first looks for a quote with more than one row for the same option; if any exist it changes nothing and stops with a message listing the key and the row ids. Settle those rows by hand (decide with the maintainers which price stands), then deploy again. The latest audited backup held 75 rows and no duplicates. The index is built concurrently, and `down` only drops the index and keeps every row. The quote form already looks the row up before saving, and the model refuses a second row with a validation error.

### Deploy step: user language column

The release that adds `users.locale` needs no special order or backfill. The migration adds a nullable column with no default (existing users stay NULL, meaning no language chosen, and receive mail in English) and a check constraint allowing only `en`, `fr` or NULL. `down` drops the constraint and the column and touches no other data. A user's value is saved when they pick a language while signed in.

### Deploy step: booking status column

The release that adds `sub_space_bookings.booking_status_id` copies each booking's status into it when the migration runs, and from then on the app reads only that column, and the release that follows stops writing the old status rows (they stay as history, and deleting a booking still removes its own). Old code writes a status only to the old status table (the old `web` and `worker` containers run it until compose has replaced them), which would leave the column empty or stale. The deploy recreates `web` and `worker` together, and the worker does not need to be stopped first. The release was deployed in this order:

1. Deploy as usual (`web` runs the migrations on boot). The migration stops, changing nothing and listing booking ids, if a booking does not have exactly one status row linked both ways; fix those rows first (the booking status query under "Before merging to master" lists them).
2. After the deploy, a one-off task (`bookings:reconcile_statuses`) copied over any status the old code wrote to the old status table. It was run exactly once, in the 2026-11-15 release, and changed no bookings. It and its undo task (`bookings:restore_reconciled_statuses`) were then removed, because running it again would copy stale statuses from the old table over newer ones. Nothing needs to be run for this step any more.

The `booking_status_reconciliations` table the migration created stays; the app never writes or deletes its rows. Rolling the migration back refuses while that table has rows (export the table, for example with `COPY ... TO`, and clear it first); with no rows it drops the new column and the record table. The old status table is untouched.

### Deploy step: shop order status column

The release that adds `orders.status` (migration `20261118120000`) copies each shop order's status from its `order_statuses` row into the new string column (`in_progress` or `completed`, NOT NULL, default `in_progress`, check `orders_status_check`). Nothing is moved: `orders.order_status_id`, its foreign key and the `order_statuses` table stay, and the app keeps writing `order_status_id` next to `status`, so rolling the code back to the previous release still reads the right status. The same release adds the record table `archive.order_status_settlements` (migration `20261118120100`; not in `db/schema.rb`, which lists only the public schema). `web` runs the migrations on boot.

Code from before the release writes only `order_status_id`. That happens in the old `web` container until compose replaces it, and again whenever the code is rolled back while the column is in place: a checkout then leaves `status` at `in_progress`. The app treats an order as completed when either column says so, so such an order is never served as an open cart or charged twice, but `status` stays stale until it is settled.

1. Before merging, read only on production: `Order.left_joins(:order_status).group("order_statuses.name").count` must list only "In progress" and "Completed" (the 2026-11-14 backup: 35 and 185, no order without a status). Otherwise the migration stops, changing nothing, and names the other statuses with their counts; settle those orders with the maintainers first.
2. Deploy as usual.
3. After the deploy, run the read-only check: `docker compose -f docker-compose.production.yml exec web bin/rails orders:status_check`. It prints "no shop order has an order_status_id that disagrees with its status", or lists each order that disagrees and exits non-zero, changing nothing.
4. If it lists orders, and the owner approves, run `docker compose -f docker-compose.production.yml exec web bin/rails "orders:status_check[apply]"`. It settles towards completed only: each listed order that either column says is completed gets `status` `completed` and the "Completed" `order_statuses` row, after its id, old `status`, old `order_status_id` and the time are recorded in `archive.order_status_settlements`, in one transaction; it prints each change. It never reopens an order. Any other mismatch (an order in progress with no `order_statuses` row) is left as it is and still listed; settle it by hand with the maintainers. Running it again changes nothing more.

**After a code rollback, and after redeploying this release on top of one:** repeat steps 3 and 4 (check, then apply when the owner approves). To undo a settlement, set each order's `status` and `order_status_id` back to `previous_status` and `previous_order_status_id` from `archive.order_status_settlements`.

Rolling back the migrations: `20261118120100` drops the record table only while it is empty, and otherwise stops, changing nothing (export the rows first). `20261118120000` drops only the new column and its check; it refuses, changing nothing, while any order's `status` differs from its `order_statuses` row.

### Deploy step: booking status as a string

The release that adds `sub_space_bookings.status` (migrations `20261118130000` and `20261118130100`) needs no manual step before the deploy; `web` runs them on boot. The first stops, changing nothing, if a booking has no `booking_status_id` or one whose `booking_statuses` row is not Pending, Approved or Declined, and lists those bookings with the name it found (the query under "Before merging to master" lists them in advance). Otherwise it adds the column, copies `pending`, `approved` or `declined` from each booking's status row in one statement, with the column NOT NULL and defaulting to `pending`, and adds the check `sub_space_bookings_status_check`. The second creates `sub_space_booking_status_settlements`, the record of the settle task below. Nothing is moved: `booking_status_id`, its foreign key, `booking_statuses`, `sub_space_booking_statuses` and `booking_status_reconciliations` stay, and every status change writes `booking_status_id` beside `status`. While the two disagree, every page, the calendar feed and every decision (approve, decline, bulk changes, who may edit) read one rule: a decision wins over pending (approved or declined in either column beats pending in the other), so nothing moves a decided booking back to pending or decides it twice; approved against declined is a conflict, read from the status row and left for a person to settle. The booking JSON of `get_sub_space_booking` gains a `status` key and keeps `booking_status_id`. Rehearsed on a copy of a recent backup: 4,348 bookings (1,101 pending, 3,218 approved, 29 declined), every row equal to its status row, `down` restored the table exactly, and a settle of one simulated stale row recorded and changed only that row.

Old code writes only `booking_status_id`: the old containers until compose has replaced them, and any older image put back after a rollback. A booking it creates gets the default `status` `pending`, and a status it changes leaves `status` behind; the rule above reads both correctly whenever the status row holds a decision over pending. So:

1. After the deploy, once `docker compose -f docker-compose.production.yml ps` shows only the new `web` and `worker`, run `docker compose -f docker-compose.production.yml exec web bin/rails bookings:status_check`. It only reads: it lists each booking whose `status` disagrees with its status row, with what `[apply]` would do (`settle`, `kept` or `conflict`), and the count, changes nothing, and exits non-zero while any are listed.
2. If it lists any, run `bin/rails "bookings:status_check[apply]"` the same way. It never moves a booking backwards. `settle` (status pending, row approved or declined): `status` takes the row's decision; each change is recorded (booking, old and new status, time) in `sub_space_booking_status_settlements` before the booking row changes, in one transaction with the rows locked; `updated_at` is left alone. `kept` (status approved or declined, row pending): `status` holds the later decision and is what the app reads; nothing changes. `conflict` (approved against declined): nothing changes; decide with the maintainers which stands and set both columns by hand (`status` and the matching `booking_status_id`). After applying it lists what is left the same way and exits non-zero while any remain (`kept` and `conflict` rows stay listed until settled by hand). It calls no outside service and is safe to run again. To put a settled status back, read the record: `SELECT sub_space_booking_id, old_status, new_status, settled_at FROM sub_space_booking_status_settlements ORDER BY id;`.

Rollback: an older image keeps working, because `booking_status_id` was kept up to date; while it runs, `status` can fall behind again. Before deploying this release again, or a later one, run step 1 and, if needed, step 2 once the new code is up. Rolling the migrations back by hand is rarely needed: `bin/rails db:migrate:down VERSION=20261118130100` refuses while the record table has rows (export it, for example with `COPY ... TO`, and clear it first), and `VERSION=20261118130000` refuses, with the count and changing nothing, while any booking's `status` differs from its status row (that status exists nowhere else; settle it first); otherwise it drops only the check and the `status` column.

### Repeat rules stored in Toronto time

From this release the calendars write the start of a repeat rule (`events.recurrence_rule`, `staff_unavailabilities.recurrence_rule`) as Toronto wall-clock time (`DTSTART;TZID=America/Toronto:20270310T100000`) instead of a UTC stamp (`DTSTART:20270310T150000Z`). The app reads both forms the same way. Older releases cannot read the Toronto form, so rolling the code back past this release after rules have been saved needs those rules turned back into the UTC form first.

The migration `StoreRepeatRulesInTorontoTime` (20261109130000) rewrites the stored rules to the Toronto form. Its production run is approved, and like every migration it runs when the new `web` boots, so it runs with this release. What it does:

- It changes only the `DTSTART` line, and only when the Toronto wall time names the same instant (no reader takes the series start from this line, so the calendar feeds and Google see the same rule); a rule with two start lines, no `RRULE` line, a start that is not a date, or a start in the second 1:30 of the night the clocks go back is left as it is and named in the migration output (`<table> <id> left as it is: <reason>`). `updated_at` is not touched, and Google needs no new push (it only receives the `RRULE` and `EXDATE` lines, which do not change).
- Every rewrite is recorded in `recurrence_rule_rewrites` (table, row id, old text, new text, migration version). The output ends with `<table>: <n> of <m> rules with a start rewritten`.
- Rolling it back (`bin/rails db:migrate:down VERSION=20261109130000`) puts the recorded old text back, skips rows deleted since, and drops the record table. It refuses, changing nothing, while any rewritten rule has been edited since; the message gives the count. Those rules can be listed with `SELECT r.table_name, r.record_id FROM recurrence_rule_rewrites r JOIN events e ON r.table_name = 'events' AND e.id = r.record_id WHERE e.recurrence_rule IS DISTINCT FROM r.new_rule` (and the same with `staff_unavailabilities`).

Rehearsed on a copy of a recent backup: 344 rules (18 events, 326 unavailabilities), all rewritten, none left as they were; every rewritten rule gave the same start, feed text, Google lines and server occurrences; down restored the rules exactly (checksums of the rule and of every other column equal to before); a second up gave the same text; a down after one rule was edited refused and changed nothing.

### Deploy step: one row per locker setting

The release that adds `index_locker_options_on_name` (migration `20261223110000`) needs no manual step; `web` builds the unique index on `locker_options.name` on boot. If a setting is stored twice the migration stops, naming the setting and the row ids, and changes nothing. Keep the row holding the value in use, settle the others by hand with the maintainers' approval, and deploy again. Rolling it back only removes the index, but this release cannot save a locker setting without it: put the previous image back first.

### Deploy step: one dismissal per user and announcement

The release that adds the unique index on `announcement_dismisses (user_id, announcement_id)` needs no manual step; `web` runs the migration on boot. If any user has more than one dismissal row for the same announcement, the migration stops, changing nothing, and says how many pairs. Remove the extra rows by hand (they are exact repeats), then deploy again. Rolling back only drops the index.

### Deploy step: one pending volunteer hour per submission

The release that adds the partial unique index on `volunteer_hours (user_id, volunteer_task_id, date_of_task, total_time)` for rows with `approval IS NULL` needs no manual step; `web` runs the migration on boot. If a person already has two identical pending hours the migration stops, lists the ids and changes nothing; ask the maintainers how to settle those rows, then deploy again. The pages for logging, approving and rejecting hours by hand have since been removed, so no new pending hours are written: hours come only from approved task requests, which are stored approved.

`bundle exec rake volunteer_awards:duplicates` lists, read only, the users who hold more than one task award (`cc_moneys` row) for the same task. It prints ids and changes nothing.

### Deploy step: one faculty membership grant per semester

The release that adds `index_memberships_on_paid_grant_user_tier_and_end` (migration `20261117080000`, a partial unique index on `memberships (user_id, membership_tier_id, end_date)` for `paid` rows with no Shopify draft order) needs no manual step; `web` builds the index concurrently on boot. It makes the database refuse a second faculty membership for the same user and semester. Memberships bought through a Shopify draft order are not covered, and custom grants and orders matched by email always get a new end date, so they are not refused. The 2026-11-14 backup holds no duplicate. If one appears before the deploy, the migration stops, builds no index, changes no row and lists the membership ids. Since `web` runs it on boot, the new `web` does not start (see "Deploy"): put the old image back, let the maintainers decide which row to revoke, then deploy again. This read-only query must return 0 rows before the deploy: `SELECT user_id, membership_tier_id, end_date FROM memberships WHERE status = 'paid' AND shopify_draft_order_id IS NULL GROUP BY 1, 2, 3 HAVING count(*) > 1;`. Rolling back only drops the index.

### Deploy step: one task award per user and task

The release that adds `index_cc_moneys_on_user_and_task_award` makes the database refuse a second `cc_moneys` row for the same user and volunteer task. `web` runs the migration on boot; it needs no manual step. The 2026-11-01 backup holds 8 user/task groups with 31 extra award rows (2 to 11 rows per group). Those old awards are kept: people may have spent them, and nothing is deleted, reversed or changed in amount. The migration adds `cc_moneys.legacy_duplicate` (default false), sets it true on every row after the first of each existing pair, and builds a partial unique index on `(user_id, volunteer_task_id)` for rows with a task that are not flagged. It prints each pair with the row it kept and the rows it flagged. If one of the extra rows was created after the migration started it stops, flags nothing and lists the ids. Balances are unchanged (`get_total_cc` still sums every row). Paying an award the index refuses counts as already paid: nothing is written and no hour is added. A deliberate admin re-award of the same task to the same user now needs a manual credit without a `volunteer_task_id`. `down` drops the index and the column, which restores the table exactly; re-running `up` flags the same rows. `rake volunteer_awards:duplicates` still lists the old pairs, flagged or not.

`users.wallet` is no longer written: balances come from the `cc_moneys` sum, which is also what user JSON sends as `wallet`. The column keeps each user's last stored value and can be dropped in a later release.

### Deploy step: claiming unclaimed CC Money

The release that adds `purchaser_email` and `claim_token_generation` to `cc_moneys` needs no manual step; `web` runs the migration on boot. It only adds the two columns (the generation starts at 0, the email empty) and changes no row; rolling back drops them.

From then on an unclaimed CC purchase can be claimed only by the signed-in account whose email equals the purchase email, and a mailed link expires after 30 days. Unclaimed rows bought before the release have no recorded purchase email, so their old links are refused. Nothing is lost: on `/admin/cc_moneys` an admin enters the buyer's address and presses Resend, which records the address, replaces earlier links and mails a new one. Resending a row always revokes the links sent before. Each resend that is sent is kept in `cc_money_claim_email_resends` (row, admin, address, time); those rows are only ever added. The release that adds that table needs no manual step (`web` runs the migration; rolling back drops the table, so export it first once resends exist).

The same page lets an admin correct the purchase email of an unclaimed row (a mistyped address): the new address replaces the stored one, every earlier link stops working and a new link is mailed to the new address. Each correction is kept in `cc_money_email_corrections` (row, admin, old address, new address, time); those rows are only ever added. The release that adds that table needs no manual step (`web` runs the migration; rolling back drops the table, so export it first once corrections exist).

### Deploy step: training skill lists clean-up

The release that adds `training_skill_list_changes` (migration `20261107100000`) and cleans the training skill lists (`20261107100100`) needs no manual step; `web` runs both on boot. The clean-up rewrites `trainings.list_of_skills_en` and `list_of_skills_fr` to one shape (names stripped, no blank items, joined with `, `). Only a value that differs from that shape is changed, and each change is recorded in `training_skill_list_changes` (training, column, old value, new value) in the same transaction; the output ends with `<n> lists rewritten` per column. On a copy of a recent backup it rewrote about 54 values (the table holds 36 trainings). Running it again changes nothing. The data cannot make it stop.

Verify afterwards (read only): `SELECT column_name, count(*) FROM training_skill_list_changes GROUP BY 1;` matches the counts in the migration output, and the training pages list the same skills as before.

Reversible: `down` of the clean-up puts every recorded old value back and marks the record restored, but only while each column still holds the value the migration wrote. If any was edited since, or its training is gone, it stops, changes nothing and names the training ids; settle those by hand first. The record table is never dropped, not even by `down` of `20261107100000`.

### Deploy step: legacy preferred locker text

The release that drops `locker_rentals.preferred_locker` (migration `20261107200000`) removes an old free-text column that was empty in every row and unused; the link to the preferred locker is `preferred_locker_id`, which stays. If any row holds text the migration stops, changes nothing and names the count, which stops the deploy. The first query under "Before merging to master" counts those rows. If it is not 0, copy that text somewhere safe (for example with `COPY (SELECT id, preferred_locker FROM locker_rentals WHERE preferred_locker <> '') TO ...`), decide with the maintainers what it means, clear it, then deploy again.

Verify afterwards (read only): `SELECT column_name FROM information_schema.columns WHERE table_name = 'locker_rentals' AND column_name = 'preferred_locker';` returns no row, and the locker rental pages show the preferred locker as before.

Reversible in shape only: `down` adds the column back as a nullable string with no default. There is nothing to restore, since the migration refuses to drop text.

### Deploy step: volunteer task join state

The release that adds `volunteer_task_joins.state`, `state_changed_at` and `state_changed_by_id` (migration `20261107210000`) and re-derives closed joins (`20261107220000`) needs no manual step; `web` runs both on boot. The first adds the columns (state `joined`, `completed`, `left` or `removed`, with a check constraint, a foreign key that is nullified when the user is deleted, and indexes) and fills the state from the old `active` flag: active is `joined`; otherwise `completed` when the user has an approved request for the task, and `removed` for the rest. Closed rows take their `updated_at` as the time of the change, and the actor stays empty. `active` is not touched. The second gives any row still marked `joined` with `active` false the state the same rules give, recording each change (join, old state and time, new state) in `volunteer_task_join_state_changes`. Neither can stop on the data.

Verify afterwards (read only): `SELECT state, active, count(*) FROM volunteer_task_joins GROUP BY 1,2 ORDER BY 1,2;` shows `joined` only with `active` true, and no other state with `active` true.

Reversible until the new code writes a state the old data cannot give back. `down` of `20261107220000` puts the recorded rows back and keeps its record table. `down` of `20261107210000` refuses, changing nothing, once any join has the state `left` or a recorded actor, because neither exists anywhere else. From then on, do not roll the code back past this release (see "Rollback limits").

### Deploy step: restored categories and equipment

The release that restores the lost categories (migration `20261108000001`) needs no manual step; `web` runs it on boot. It puts back the categories of 35 project proposals and the category and equipment of one repository, which were lost between two earlier production backups. The rows are embedded in the migration (course codes and equipment names only). A proposal or repository that still exists and still has no categories (or no equipment) gets its rows; one that has rows since, or no longer exists, is left alone, and no existing row is updated or deleted. Every inserted row is recorded in `restored_rows` by the statement that inserts it. The output ends with `restored <n> rows; skipped ...`. Running it again inserts nothing. It cannot stop on the data.

Verify afterwards (read only): `SELECT table_name, count(*) FROM restored_rows GROUP BY 1;` (37 rows, 36 categories and 1 equipment, when every parent was still empty; fewer means some parents had rows by then, which the output lists as skipped), and the restored proposals show their course again.

Reversible while the rows are untouched: `down` deletes exactly the recorded rows, and only if every one still has the parent, name and `updated_at` it was inserted with; otherwise it stops, changes nothing and keeps `restored_rows`. It drops `restored_rows` only when no record is left in it.

### Deploy step: booking access request status

The release that adds `user_booking_approvals.status`, `decided_by_id`, `decided_at` and `reason` (migration `20261109120000`) needs no manual step; `web` runs it on boot. Declined and revoked requests are kept with a status instead of being deleted. The migration sets each existing row's status from `approved` (true is `approved`, anything else `pending`), adds a check constraint on the four statuses and an index, and leaves `approved` and `staff_id` as they are; the model keeps `approved` equal to "status is approved". Existing rows get no decider, time or reason. It cannot stop on the data.

Verify afterwards (read only): `SELECT status, approved, count(*) FROM user_booking_approvals GROUP BY 1,2;` shows `approved` only with `approved` true and `pending` only with false or NULL, and the admin booking page lists the same pending and approved requests as before.

Reversible until a decision is recorded: `down` refuses, naming the counts and changing nothing, once any request is declined or revoked, has a decider, time or reason, or has a status that differs from `approved`. Older code shows declined and revoked requests as pending, so do not roll the code back once staff have declined or revoked one.

### Deploy step: rooms with bookings cannot be deleted

The release that changes the foreign key from `sub_space_bookings.sub_space_id` to `sub_spaces` from cascade to restrict (migration `20261110090000`) needs no manual step; `web` runs it on boot. Until now deleting a room also deleted its bookings. From this release the admin page refuses to delete a room that has bookings and says why, and the database refuses a direct delete as well. The migration changes only the constraint (it validates the existing rows, which already satisfy it), so it cannot stop on the data.

Verify afterwards (read only): `SELECT confdeltype FROM pg_constraint WHERE conrelid = 'sub_space_bookings'::regclass AND confrelid = 'sub_spaces'::regclass;` returns `r` (restrict; `c` was cascade).

Reversible: `down` restores the cascade exactly. A room that has to go now needs its bookings settled first; nothing deletes them for it.

### Deploy step: one repository title per owner

The release that adds `index_repositories_on_user_id_and_title` (unique over owner and title, migration `20261112150000`) needs no manual step; `web` runs it on boot. It makes the database refuse a second repository with the same title for the same owner, hidden repositories included and case-sensitive, the rule the model validation already applies. If an owner already holds a title twice, the migration stops, changes nothing and lists the titles and row ids, which stops the deploy; the query under "Before merging to master" finds them first. Settle those rows by hand with the maintainers (for example by renaming one), then deploy again. A copy of a recent backup had no duplicates, deleted rows included. The index is built concurrently, so it waits for open transactions.

Verify afterwards (read only): `SELECT indexdef FROM pg_indexes WHERE indexname = 'index_repositories_on_user_id_and_title';` returns one row. An interrupted build leaves an invalid index of that name; the next run of the migration drops and rebuilds it.

Reversible: `down` only drops the index and keeps every row.

### Deploy step: repository search words

The release that adds `repositories.search_vector` (migration `20261215100000`) needs no manual step; `web` runs it on boot. It creates two text search configurations (`english_unaccent` and `french_unaccent`) and a stored generated column that PostgreSQL fills from each repository's title and description, with a GIN index. No stored value changes. Adding the column rewrites the `repositories` table under an exclusive lock: about half a second on a copy of a recent backup (2,579 rows), during which pages that read repositories wait. The migration gives up after waiting 5 seconds for the lock, which stops the deploy; deploy again when the site is quieter.

Verify afterwards (read only): `SELECT count(*) FROM repositories WHERE search_vector IS NULL;` returns 0, and `SELECT cfgname FROM pg_ts_config WHERE cfgname LIKE '%_unaccent';` returns both configurations. `db/schema.rb` carries the configurations (written by the schema dumper right after the extensions), so a database built from it has them.

Reversible: `down` drops the index, the column and the two configurations and leaves every row as it was. The previous image runs with the column in place.

### Deploy step: every user has a name and a username

The release that makes `users.name` and `users.username` NOT NULL, each with a check that it is not blank (`users_name_present_check`, `users_username_present_check`, migration `20261215130000`), needs no manual step; `web` runs it on boot. The model already requires both, so no page or endpoint changes; the database now refuses a missing or blank value from writes that skip validations as well. If any user, deleted ones included, has a missing or blank name or username, the migration stops, changes nothing and gives the counts, which stops the deploy; settle those rows by hand with the maintainers, then deploy again. A copy of a recent backup had none. Each check is added without validation, validated without blocking writes, and then the column is set NOT NULL; every step waits at most 3 seconds for its lock and is retried. It took well under a second on that copy.

Before merging (read only): `SELECT count(*) FILTER (WHERE name IS NULL OR name !~ '\S'), count(*) FILTER (WHERE username IS NULL OR username !~ '\S') FROM users;` returns `0 | 0`.

Verify afterwards (read only): `SELECT conname FROM pg_constraint WHERE conrelid = 'users'::regclass AND conname LIKE 'users_%_present_check';` returns both checks, and `SELECT column_name, is_nullable FROM information_schema.columns WHERE table_name = 'users' AND column_name IN ('name', 'username');` returns `NO` for both.

Reversible: `down` makes both columns nullable again and drops the two checks; no row changes.

### Deploy step: membership status default

The release that changes the column default of `memberships.status` from `paid` to `pending` (migration `20261113110000`) needs no manual step; `web` runs it on boot. The model has always created memberships as pending; only a row inserted without a status (raw SQL, `insert_all`) used the column default, and would have counted as paid. No existing row is read or written, and it cannot stop on the data.

Verify afterwards (read only): `SELECT column_default FROM information_schema.columns WHERE table_name = 'memberships' AND column_name = 'status';` names `pending`.

Reversible: rolling it back sets the default to `paid` again and changes no row.

### Deploy step: API idempotency keys

The release that creates `api_idempotency_keys` (migration `20261113120000`) needs no manual step; `web` runs it on boot. From this release `POST /api/v1/training_sessions` needs an `Idempotency-Key` header: a repeat of the same request with the same key gets the first answer instead of creating a second session, and the same key with a different request is refused (see `doc/api/v1/`). Each key is stored with its user, a digest of the request and the answer given. Release the staff app version that sends the header on the same day; until then, creating a training session from the app is refused with `idempotency_key_required`. Rows are never pruned: they are small, and an old row only answers a repeat of its own submission. A user's rows are deleted with the user. The migration only creates the table.

Verify afterwards (read only): after a session is created from the staff app, `SELECT count(*) FROM api_idempotency_keys;` is at least 1.

Reversible: rolling it back drops the table and its rows, after which a repeated request can create twice. Export the table first if it is needed.

### Deploy step: uOEng profiles

The release that creates `uoeng_profiles` (migration `20261113150000`) needs no manual step; `web` runs it on boot. Each uOEng profile record holds the latest answer the uOEng student-information service gave about a user, one record per user (a unique index on `user_id`, so a card tap and a staff check at the same time write one record). The user's own fields are never changed by it. Faculty reports and the new users report show the faculty from the uOEng profile record where there is one, and the user's own faculty otherwise. A uOEng profile record is deleted with its user. The migration only creates the table.

Verify afterwards (read only): `SELECT source, count(*) FROM uoeng_profiles GROUP BY 1;` grows as members tap in or staff run the faculty membership check.

Reversible: rolling it back drops the table and every uOEng profile record; reports then show the users' own faculty, and the next check after a redeploy fetches the answers again.

### Deploy step: proof for uOttawa identities

From this release, a uOttawa student, faculty or staff identity (the identities that get internal prices) can be chosen at sign-up or on the profile only with a confirmed `@uottawa.ca` email (the exact domain, in any case; a new account with one may choose before confirming, as it cannot sign in until then). Switching from one such identity to another needs the same proof. Existing accounts keep their identity; nothing is rewritten, and no manual step is needed.

To list the existing accounts with an internal identity and no confirmed uOttawa email, by id only (read only, changes nothing): `docker compose -f docker-compose.production.yml exec web bin/rails users:internal_without_proof`. The last line gives the count.

### Deploy step: payments checkout records and ledger

The release that adds `payment_checkouts`, `payment_ledger_entries` and two columns on `locker_payments` (migrations `20261115140000` to `20261115140400`) needs no manual step; `web` runs them on boot. Locker payments still run on `locker_rentals.shopify_draft_order_id` and `locker_payments`; the app writes the new tables beside them (a stored, replaced or removed draft, a recorded payment, a refund) and reads them for no decision.

- `payment_ledger_entries` is append-only: a trigger refuses every UPDATE, DELETE and TRUNCATE on it. A reversal entry must point at a payment entry with the same provider and provider reference (a composite foreign key). `db/schema.rb` carries the trigger and its function as SQL, so a database built from the schema has them too.
- The migrations copy, never move. A rental awaiting payment with a draft id becomes an `open` checkout; an active rental with a draft id and a payment time becomes a `paid` one; an active rental with a draft id but no payment time is skipped (its draft is checked at Shopify later). Every locker payment gets a `payment` ledger entry and points at it (`ledger_entry_id`); a refunded one also gets a `reversal` entry. The rows written are listed in `payment_checkout_backfills` and `payment_ledger_backfills`. On the 2026-11-14 backup this wrote 1 open and 4 paid checkouts, skipped 4 rentals, and wrote no ledger entries (no locker payments yet).

Verify afterwards (read only): `SELECT status, count(*) FROM payment_checkouts GROUP BY 1;` matches the migration log line; `SELECT count(*) FROM payment_ledger_entries;` equals the number of locker payments plus the refunded ones; `SELECT tgname FROM pg_trigger WHERE tgrelid = 'payment_ledger_entries'::regclass AND NOT tgisinternal;` lists `payment_ledger_entries_no_change` and `payment_ledger_entries_no_truncate`.

Checking the records: the recurring task `locker_payment_records_check` (`LockerPaymentRecordsCheckJob`, daily at 4:30am) compares the old columns with the new tables and reports each kind of difference to the error tracker as `locker payment records differ: <check>`, with the row ids. It changes nothing, except that it asks Shopify about each stored draft whose state the rental does not settle (the rentals the copy skipped, among others) and records that checkout when Shopify's answer is clear: paid; gone (void); or still payable, which is recorded void with its draft queued for removal by `locker_voided_draft_cleanup` (below), as leaving awaiting payment voids a checkout (none of these rentals awaits payment); the rental keeps its stored id until the cleanup has removed the draft. Any other answer is reported as `checkout_status_unclear`. Refunded payments copied at migration have no `reversed_at` and are reported as `reversal_differs` until that is filled. To run it once by hand in the `web` container: `bin/rails runner 'LockerPaymentRecordsCheckJob.perform_now'`.

Reversible: rolling back removes exactly the recorded checkouts and ledger entries and clears the links, then drops the new columns, the tables, the trigger and its function. It refuses, changing nothing, if a recorded row changed since, and the table and column migrations refuse while anything not written by the copy is left in them (export and settle those rows first). Once the app has written its own rows there, the rollback refuses until they are exported and settled.

The release with migration `20261115160000` (`AllowClaimedPaymentCheckouts`) serves the locker pay link from the rental's open checkout record. A checkout is now claimed before Shopify is asked for a draft, so `payment_checkouts.provider_id` may be null while a claim has no draft yet; a `paid` checkout must have one (check constraint `payment_checkouts_paid_has_provider_id_check`). The migration changes no row and needs no manual step. A rental awaiting payment whose stored draft has no checkout record yet opens one on its next page view. Rolling it back refuses, changing nothing, while any checkout has no provider id. To see them (read only): `SELECT id, reference_id, status, created_at FROM payment_checkouts WHERE provider_id IS NULL;`. An open one is a checkout whose draft was not made or not taken yet, and the renter's next view reuses it; a void one is a claim whose rental moved on.

Removing voided locker drafts: when a rental starts a new term, last term's open checkout is voided and, when it has a Shopify draft, queued for removal (`payment_checkouts.cleanup_status = 'pending'` and `cleanup_queued_at`, migration `20261115170000`, which only adds three nullable columns, two check constraints and an index; it changes no row). A cleanup is allowed only on a checkout with a draft and a queue time that is void, or paid once its cleanup found the draft paid. The request that started the term tries the removal once. When a staff update starts the term and Shopify does not settle the old draft in that attempt, the notice says the previous pay link will be removed in the background (`lockers.flash.rental_updated_old_link_pending`) instead of the plain update notice; it is never the cancellation warning. the recurring task `locker_voided_draft_cleanup` (`LockerVoidedDraftCleanupJob`, every hour at minute 32) tries again every queued checkout that no attempt has held for the last 30 minutes, at most 100 a run. Each attempt claims the row first (`cleanup_attempted_at`), so two runs never work on one checkout and a run is safe to repeat. The draft is fetched and must carry this environment's locker tag; the outcome is written on the checkout: `deleted`, `gone` (Shopify no longer had it) or `paid`. A paid draft is never deleted: it is reported as `locker voided draft cleanup: a voided checkout's draft was paid`, with the checkout ids, for staff to settle the payment. Anything else (Shopify refuses or does not answer, a draft of another environment) leaves the checkout queued and is reported once per run as `locker voided draft cleanup: drafts not removed`, with each checkout's reason and how many hours it has been queued (`queued_hours`). The rental's stored draft id is forgotten only while it is still that draft. Checkouts voided before this release are not queued. To see what is queued (read only): `SELECT id, reference_id, provider_id, cleanup_queued_at, cleanup_attempted_at FROM payment_checkouts WHERE cleanup_status = 'pending';`. To run it once by hand in the `web` container: `bin/rails runner 'LockerVoidedDraftCleanupJob.perform_now'`. Rolling the migration back refuses, changing nothing, while any checkout has a cleanup recorded.

The records check also reports `open_checkout_not_awaiting` (the open checkout of a stored draft whose rental does not await payment and is not active with a payment time, so the draft is still payable; it only reports, see the release checklist), `stale_claim` (an open checkout claimed more than a day ago that still has no draft) and `paid_draft_without_checkout` (an applied locker payment whose stored Shopify order names, by this environment's checkout tag or by `draft_order_id`, a checkout or draft the rental has no checkout record with a draft of, so no checkout was marked paid by it; seen only while the order's payload is kept).

Payments through a voided checkout (migration `20261116140000`, `AddDraftOrderToLockerPayments`, which adds the nullable column `locker_payments.shopify_draft_order_id` with an index and lets `hold_reason` take `checkout_void`; it changes no row and needs no manual step): a rental's open checkout is now voided whenever the rental leaves awaiting payment (cancelled, back to review, assigned active by staff) as well as at a new term, and its draft is queued for removal as above; a claim with no draft yet is voided without a queue. A staff update that leaves awaiting payment tries the removal once, like a new term. Each locker payment records the draft its order names: the order's tags carry the tags of the draft it was made from, among them the checkout tag (`<environment tag>_checkout_<checkout id>`, for example `makerepo_checkout_12` on production), and the draft of that checkout of the rental is the one named; a checkout tag of another environment, or two different ones, names none. An order body that names its draft by `draft_order_id` instead (the order body Shopify sends today names none) is read as before. A legacy draft made before drafts carried a checkout tag names none. A payment whose order names a draft of a voided checkout of the same rental is held with the reason `checkout_void` (shown to staff under "Paid, needs a decision"), not applied: staff refund or dismiss it; assigning the rental never settles it. A payment for a cancelled rental is still held as `rental_cancelled`. Every payment recorded through a named draft, applied or held, marks that draft's checkout `paid`, whether it was open or voided (a queued removal is recorded `paid` with it), and a voided draft the cleanup finds paid marks its checkout `paid` too: the checkout says the money arrived, and the hold keeps it off the rental. A payment whose order names no draft pays only the open checkout of the rental's stored draft, as before. While a rental has a payment held as `checkout_void`, `rental_cancelled`, `renter_ineligible` or `not_activatable` it cannot be moved into awaiting payment (staff update, approval or renewal); the save is refused with the message `held_payment_undecided`, and staff settle the payment first. A held `already_paid` duplicate does not block it. While such a payment is held, the rental page serves no pay link and claims or drafts no new checkout (it says the payment is being processed); a hold recorded while a draft is being made voids that claim and removes the draft. Rolling the migration back refuses, changing nothing, while any payment records a draft or is held as `checkout_void`. To see them (read only): `SELECT id, locker_rental_id, status, hold_reason, shopify_draft_order_id FROM locker_payments WHERE shopify_draft_order_id IS NOT NULL OR hold_reason = 'checkout_void';`.

### Deploy step: archived legacy tables

Migration `20261116200000` (`ArchiveUnusedLegacyTables`) moves the tables nothing reads any more into a Postgres schema named `archive`, with their rows, indexes, sequences and constraints: `discount_codes`, `price_rules`, `friendly_id_slugs`, `proficient_projects_users`, `job_order_options`, `job_order_quotes`, `job_order_quote_services`, `job_order_quote_options`, `job_order_quote_type_extras` and `print_orders`. It also removes `cc_moneys.discount_code_id` after copying its values to `archive.cc_money_discount_codes`. No file attachment row is changed. The migration bounds its lock waits (`SET LOCAL lock_timeout = '5s'`): if a live table stays locked longer, it fails and rolls back whole, and the next boot tries again. Foreign keys between an archived table and a live one are dropped and recorded in `archive.dropped_foreign_keys`. `web` runs it on boot; no manual step.

Before it changes anything it checks that every legacy row is represented in the new tables (print orders imported as job orders, options on tasks, old quote lines on task quotes and line items, files of print orders and options on tasks), and stops with the counts if one is not. On the 2026-11-14 backup every check was 0; 5 old quotes that belong to no order are archived as they are.

`db/schema.rb` lists only the schemas on the search path (`public`, the default `ActiveRecord.dump_schemas = :schema_search_path`), so the archive schema and its tables are not in it, and a database built from the schema has no archive schema. Do not add `archive` to `schema_search_path`: the app would see the tables again. The archive schema is created by the role that runs the migrations; in production `web` and `worker` both connect as `postgres` (`docker-compose.production.yml`), which owns it, so no grant is needed. If the app ever connects as another role, that role needs no access to `archive`. To read them, name the schema (read only):

```sql
SELECT table_name, count(*) FROM information_schema.tables WHERE table_schema = 'archive' GROUP BY 1;
SELECT * FROM archive.print_orders WHERE id = 1;
SELECT * FROM archive.dropped_foreign_keys ORDER BY 1, 2;
```

Verify afterwards (read only): `SELECT count(*) FROM archive.print_orders;` (311 on the backup), `SELECT count(*) FROM archive.dropped_foreign_keys;` (10), and `SELECT to_regclass('public.print_orders');` is null.

Reversible: rolling back moves every table back to `public`, re-adds `cc_moneys.discount_code_id` with its index and values, recreates the recorded foreign keys and drops the archive schema. It stops, changing nothing, when a recorded foreign key cannot be recreated because a row it referenced (a user, a job order, a job option, a service, a job type extra) was deleted since; the error names the key.

### Deploy step: archived order-level job order files

Migration `20261117150000` (`ArchiveDuplicateJobOrderFileAttachments`) runs after `20261116200000` and uses its `archive` schema. It copies the file attachment rows held by job orders themselves (`active_storage_attachments` rows with `record_type = 'JobOrder'`, names `user_files` and `staff_files`) to `archive.job_order_file_attachments`, every column with the same ids plus `archived_at`, then deletes those attachment rows. No blob is purged: each of these files is also attached, under the same name, to a task of the same order, and the order page lists it there. Before it changes anything it checks that every order-level row has its blob and name on a task of its order, and stops with the counts (`<n> of <total> order-level file attachment rows have no copy on a task`) if one does not. It bounds its lock waits (`SET LOCAL lock_timeout = '5s'`) like the migration above. `web` runs it on boot; no manual step.

On the 2026-11-14 backup it archives 403 rows (350 `user_files`, 53 `staff_files`) of 189 orders; `active_storage_attachments` goes from 43175 to 42772 rows and the blob count does not change. Verify afterwards (read only): `SELECT count(*) FROM archive.job_order_file_attachments;` and `SELECT count(*) FROM active_storage_attachments WHERE record_type = 'JobOrder';` (0 unless a file was attached to an order since).

Reversible: rolling back inserts every archived row back into `active_storage_attachments` with its own id and drops the record table. It stops, restoring nothing, when an archived row's job order or blob no longer exists, naming the counts; no row is skipped. Roll this migration back before `20261116200000`, whose rollback drops the archive schema.

### Deploy step: allowed values for status and level columns

Migrations `20261117200000` to `20261117200400` (`AddValueChecksTo...Columns`) add a database check to 39 string and integer columns that hold a fixed set of values, so a value the app does not write is refused by the database. They change no row. Each check is named `<table>_<column>_check` and allows exactly the values the code writes, plus the older values rows still hold: NULL everywhere the column was nullable, a blank `users.role` (the model accepts it), `General` on project and training-requirement levels, `Client Specific` on `project_proposals.project_type` (until `20261118110000` below relabels it) and `Regular_user` on `volunteer_task_joins.user_type`. The lists are in each migration's `CHECKS`.

| Migration        | Columns                                                                                                                                                                                                                |
| ---------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `20261117200000` | `memberships.status`, `users.role`, `keys.status`, `keys.key_type`, `key_requests.status`, `key_requests.user_status`                                                                                                  |
| `20261117200100` | `locker_rentals.state`, `locker_rentals.requested_as`, `lockers.audience`, `order_items.status`, `job_order_statuses.reason`, `job_service_groups.text_field`                                                          |
| `20261117200200` | `proficient_projects.level`, `training_requirements.level`, `proficient_project_sessions.level`, `questions.level`, `learning_modules.level`, `learning_modules.scorm_status`, `exams.status`                          |
| `20261117200300` | `volunteer_tasks.status`, `volunteer_task_joins.user_type`, `programs.program_type`, `events.event_type`, `staff_needed_calendars.role`, `staff_availability_exceptions.covers`, the eight `opening_hours` day columns |
| `20261117200400` | `repositories.hidden_reason`, `project_proposals.project_type`, `project_proposals.approved`, `project_proposals.season`, `team_memberships.role`, `helps.source`                                                      |

Before adding anything, each migration counts the rows of all its columns that hold another value. If there are any it stops, changing nothing, and lists `<table>.<column>: <value> (<count>)` for each; settle those rows with the maintainers, then deploy again. Each check is added `NOT VALID` and then validated, with lock waits capped at 5 seconds (`SET LOCAL lock_timeout = '5s'`). `web` runs them on boot; no manual step. On the 2026-11-14 backup no row is outside any list, and the five migrations take under a second together. Rolling one back only drops its checks.

Migration `20261118160000` (`AddValueChecksToProposalSessionTrackAnnouncementAndRepositoryColumns`) adds five more checks the same way, with NULL allowed: `project_proposals.client_type` (`Organization / Organisation`, `Individual / Individuel`), `training_sessions.level` (`Beginner`, `Intermediate`, `Advanced`), `learning_module_tracks.status` (`In progress`, `Completed`), `announcements.public_goal` (`volunteer`, `regular_user`, `staff`, `admin`, `all`) and `repositories.share_type` (`public`, `private`). It stops the same way, changing nothing, if a row holds another value. The project proposal form and the training session forms refuse another value with a message before it reaches the database. On the 2026-11-18 backup no row is outside these lists. `web` runs it on boot; no manual step. Rolling it back only drops its five checks.

### Deploy step: bilingual project type on older project proposals

Migration `20261118110000` (`RelabelEnglishOnlyClientSpecificProjectType`) runs after `20261116200000` (it uses the `archive` schema) and after `20261117200400` (it replaces that migration's `project_proposals_project_type_check`). Older proposals hold the English-only project type `Client Specific`; the form offers the bilingual `Spécifique au client / Client Specific` for the same type. The migration copies each such proposal's id and old value to `archive.project_proposal_project_types` (with `archived_at`), sets those proposals to the bilingual label (their `updated_at` is not changed), then replaces the check with one that allows only `General`, `Spécifique au client / Client Specific`, `N/A | S/O` and NULL. The check is added like the value checks above: it stops, changing nothing, naming the values and counts, if any row still holds another value. It bounds its lock waits (`SET LOCAL lock_timeout = '5s'`). `web` runs it on boot; no manual step.

On the 2026-11-14 backup it relabels 22 proposals and changes no other row or column. Afterwards the proposal page shows the bilingual label for them, as for every other client-specific proposal, and their edit form has that type checked (before, it checked none). Verify afterwards (read only): `SELECT count(*) FROM archive.project_proposal_project_types;` (22) and `SELECT count(*) FROM project_proposals WHERE project_type = 'Client Specific';` (0).

Reversible: rolling back puts the older check back, gives each recorded proposal its old value and drops the record table. It stops, changing nothing, when a recorded proposal holds another type since (it was edited), naming the count, so no later edit is overwritten. Roll it back before `20261116200000`, whose rollback drops the archive schema.

### Deploy step: certification levels and booking access identities

Two migrations run after `20261116200000` (they use the `archive` schema). They give older rows a value the app allows, record what they changed, and then add a value check like the ones above (named `<table>_<column>_check`, added through the same guard, lock waits capped at 5 seconds). `web` runs them on boot; no manual step.

- `20261118150000` (`GiveUnleveledCertificationsTheBeginnerLevel`): certifications with no level (the model requires one; the profile showed them as Newbie and they did not count as the Beginner certification of their training) get `Beginner`, the level of the training session each came from. It copies each one's id and old level to `archive.certification_levels` (with `archived_at`), sets the level (`updated_at` is not changed), makes `certifications.level` NOT NULL and adds `certifications_level_check` (`Beginner`, `Intermediate`, `Advanced`).
- `20261118150100` (`RelabelRegularBookingApprovalIdentity`): booking access requests with the retired identity `Regular` get `Other`, the identity approving such a request already gives it. It copies each one's id and old identity to `archive.user_booking_approval_identities` (with `archived_at`), sets the identity (`updated_at` is not changed) and adds `user_booking_approvals_identity_check` (`JMTS`, `Staff`, `GNG`, `Other`). Requests with no identity stay as they are: the app allows that for requests saved before identities were required.

On the 2026-11-18 backup they relabel 16 certifications (8 active) and 25 requests (all approved) and change no other row or column; 37 requests keep no identity. Verify afterwards (read only): `SELECT count(*) FROM archive.certification_levels;` (16), `SELECT count(*) FROM certifications WHERE level IS NULL;` (0), `SELECT count(*) FROM archive.user_booking_approval_identities;` (25) and `SELECT count(*) FROM user_booking_approvals WHERE identity = 'Regular';` (0).

Reversible: rolling either back drops its check (and the NOT NULL), gives each recorded row its old value and drops the record table. It stops, changing nothing, when a recorded row holds another value since (it was edited), naming the count, so no later edit is overwritten. Roll them back before `20261116200000`, whose rollback drops the archive schema.

### Deploy step: French text for admin-entered content

Migration `20261117171500` adds the nullable column `announcements.description_fr` (no default, no backfill) and changes no row. Until an admin types a French text, French pages show the English one. Rolling back refuses while any announcement has a non-blank French text, naming the count; export those texts first.

Migration `20261117171600` adds nullable French columns to the job order catalogue: `job_types.name_fr`, `description_fr`, `comments_fr`; `job_service_groups`, `job_services` and `job_options` `name_fr` and `description_fr` (no default, no backfill, no row changed). French pages show the English text until a French one is entered on the catalogue admin forms. Shopify draft order lines keep the English option names. Rolling back refuses while any catalogue row has a non-blank French value, naming the tables and counts.

### Deploy step: wider deposit and membership price columns

Migration `20261117210000` (`WidenDepositAndMembershipPriceColumns`) runs after `20261116200000` and uses its `archive` schema. It changes `key_transactions.deposit_amount` from `numeric(5,2)` and `membership_tiers.internal_price` and `external_price` from `numeric(8,2)` to `numeric(10,2)`, the type every other stored dollar amount uses. The columns keep their names, defaults and `NOT NULL`, so no page, form or Shopify payload changes. `KeyTransaction` validates the deposit at 0 to 999.99, the range the old type held, so a larger deposit is still refused (now with a message, before the database is reached). Widening keeps two decimals, so no value changes; the migration checks it before and after. Before the change it copies every row's old value, with its row id, to `archive.key_transaction_deposit_amounts` and `archive.membership_tier_prices` (with `archived_at`). It bounds its lock waits (`SET LOCAL lock_timeout = '5s'`) like the migrations above. `web` runs it on boot; no manual step.

On the 2026-11-14 backup it records 233 deposits (largest 20.00) and 4 tiers (largest 100.00), and every value is the same before and after, and after a rollback. Verify afterwards (read only): `SELECT count(*) FROM archive.key_transaction_deposit_amounts;` equals `SELECT count(*) FROM key_transactions;` as of the deploy, and `SELECT count(*) FROM archive.key_transaction_deposit_amounts a JOIN key_transactions t ON t.id = a.key_transaction_id WHERE a.deposit_amount IS DISTINCT FROM t.deposit_amount;` is 0 unless a deposit was edited since.

Reversible: rolling back puts the old types back and drops the two record tables. Every value fits the old type exactly, so each row keeps the value it holds. It stops, changing nothing, when a value written since does not fit the old type (a deposit of 1000.00 or more, a tier price of 1000000.00 or more), naming the count. Roll it back before `20261116200000`, whose rollback drops the archive schema.

Migration `20261117220000` adds the nullable columns `learning_modules.title_fr` and `description_fr` (no default, no backfill, no row changed). French pages show the English module text until an admin enters a French one on the module form. Rolling back refuses while any module has a non-blank French value, naming the count.

Migration `20261117220100` adds the nullable columns `proficient_projects.title_fr` and `description_fr` (no default, no backfill, no row changed). French pages and the mails of members who saved French show the English project text until an admin enters a French one on the project form; staff pages and reports keep the English title. Rolling back refuses while any project has a non-blank French value, naming the count.

Migration `20261117230000` adds the nullable column `questions.description_fr` (no default, no backfill, no row changed). French exam pages show the English question until an admin enters a French one on the question form. Rolling back refuses while any question has a non-blank French text, naming the count.

Migration `20261117230100` changes no table: a French answer text is an Action Text row named `description_fr` for the answer. Rolling back refuses while any answer has a French text with content, naming the count, and otherwise changes nothing.

Migration `20261117230200` adds the nullable columns `volunteer_tasks.title_fr` and `description_fr` (no default, unlike the English columns, no backfill, no row changed). Volunteer pages and the task mails of members who saved French show the English task text until staff enter a French one on the task form; staff pages keep the English title. Rolling back refuses while any task has a non-blank French value, naming the count.

### Deploy step: every job task quote has a price

Migration `20261118100000` (`RequirePriceOnJobTaskQuotes`) makes `job_task_quotes.price` `NOT NULL`; the model already requires a price. It first counts quotes without a price and, if there are any, stops, changing nothing, naming the count; settle those quotes with the maintainers, then deploy again. It adds a check `NOT VALID`, validates it, sets the column `NOT NULL` and drops the check, each step with lock waits capped at 5 seconds (`SET LOCAL lock_timeout = '5s'`), so a stopped run can be started again. No row changes. `web` runs it on boot; no manual step. On the 2026-11-14 backup no quote of 473 lacks a price, and the rows are identical before, after and after a rollback. Rolling back makes the column nullable again and changes no row.

### Deploy step: Shopify cancelled-order webhook

The release that adds `POST /custom_webhooks/orders_cancelled` needs one manual step after the deploy: in the Shopify admin (Settings, Notifications, Webhooks), create a webhook for the event **Order cancellation** (topic `orders/cancelled`), format JSON, with the URL `https://makerepo.com/custom_webhooks/orders_cancelled` on the production store and `https://staging.makerepo.com/custom_webhooks/orders_cancelled` on the staging one, next to the existing `orders/paid` and `orders/fulfilled` webhooks. It is signed with the same webhook secret, so no credential changes. Until it is registered the endpoint simply receives nothing.

Shopify has no separate void topic: cancelling an order whose payment is pending voids that payment, and it arrives as `orders/cancelled` with `financial_status` `voided`.

What it does: a cancelled order for any product the app tracks (locker, membership, CC Money, job order) is stored in `processed_orders` as its own row (`provider_ref` `<order id>/cancelled`, topic `orders/cancelled`); a cancelled order that names none of them is answered and not stored. A redelivery stores nothing more. Membership, CC Money and job order cancellations, and the cancellation of a locker order paid by card or with no locker payment, are recorded only: nothing else changes and no mail is sent (refunds stay with staff).

Cash locker payments voided by a cancellation: when staff cancel in Shopify a locker order they had fulfilled for cash (its `<order id>/fulfilled` row is stored), Shopify voids the pending payment and the cancellation arrives with `financial_status` `voided`. Applying it reverses that locker payment once: `locker_payments.reversed_at` is set and a `reversal` entry pointing at the payment's entry is added to `payment_ledger_entries` (the payment row keeps its status; nothing is deleted or overwritten). When the rental is active and its current term rests on that payment, it goes back to awaiting payment for the same end date, its open checkouts are voided, the renter gets the checkout mail and the next view of the rental makes a new pay link. Staff get a "Cash payment voided for locker rental" mail at the team mailbox either way. When the rental is kept as it is (the payment was held or decided, the rental is no longer active, a later payment pays it, or the move is refused, for example because a held payment needs a decision or the renter is deactivated), the row's `last_error` says why (`refused: locker payment <id> reversed, rental <id> kept: <reason>`) and it is reported as `ShopOrderApplier::LockerReversalKept`; staff decide on the rental page. A cash order cancelled without its payment voided reverses nothing: `refused: locker payment <id> not reversed: cancelled order is <status>`, reported as `ShopOrderApplier::LockerCashOrderNotVoided`. These refusals are listed by `bin/rails shop_orders:refused`. A held payment that was voided no longer blocks the rental's move into awaiting payment or its pay link and is never applied by an assignment; staff dismiss it. A replayed cancellation does nothing more. No migration and no manual step.

The row's status reads `applied` once the apply job has run it (`processed_orders.status` is limited to `received`, `applied` and `failed` by a check constraint). The payload purge treats cancellations like any other applied order: their payload is blanked 90 days after they were applied, and the row stays (see "Stored order payload purge"). A cancellation applied while the order's cash delivery is stored but not applied yet fails that attempt (`ShopOrderApplier::CashPaymentNotApplied` in `last_error`) and is retried on the usual backoff, so it reverses the payment once the delivery has recorded it; if it runs out of attempts it is `failed`, and `shop_orders:reapply` runs it again. When the cash delivery itself failed too, re-run both rows of the order, the fulfilled row first and then the cancelled one (`bin/rails "shop_orders:reapply[<order id>/fulfilled]"`, then `bin/rails "shop_orders:reapply[<order id>/cancelled]"`): re-running only the fulfilled row records the payment while its failed cancellation stays failed, so the voided cash payment stays applied until the cancellation is re-run as well. A voided cancellation applied before the cash delivery was even stored finds nothing to reverse; the delivery, when it records the payment, finds that applied cancellation and reverses the payment the same way (the renter then gets the assignment mail and the checkout mail). The rows of one order are applied one at a time (a transaction-level advisory lock on the provider and order id), so a delivery and its cancellation applied at the same moment cannot miss each other. A staff refund of a payment Shopify already voided keeps the original `reversed_at`. Cancellations stored before reversals were applied were only recorded and are never run again on their own: the dispatcher hands out only `received` rows and `shop_orders:reapply` resets only `failed` ones. To list those that still name an unreversed cash locker payment (read only): `SELECT po.provider_ref, po.payload->>'financial_status' AS financial_status, lp.id AS locker_payment_id, lp.locker_rental_id, lp.status FROM processed_orders po JOIN locker_payments lp ON lp.shopify_order_id = split_part(po.provider_ref, '/', 1) JOIN processed_orders f ON f.provider = po.provider AND f.provider_ref = lp.shopify_order_id || '/fulfilled' WHERE po.topic = 'orders/cancelled' AND lp.reversed_at IS NULL;`. Staff act on each by hand (the rental page: move the rental back to awaiting payment, or settle a held payment), within 90 days of the row being applied, while its payload is still there; running such a row again is a separate decision for the maintainers.

Verify afterwards (read only): `SELECT status, count(*) FROM processed_orders WHERE topic = 'orders/cancelled' GROUP BY 1;` grows when a tracked order is cancelled in Shopify, and its rows reach `applied` (recorded).

Reversible: deleting the webhook in the Shopify admin stops the deliveries; the stored rows stay.

### Deploy step: Shopify Admin API version

The app sends every Shopify Admin GraphQL request to `/admin/api/<version>/graphql.json`, and the version comes only from the credential `production.shopify.api_version` (`staging.` and `development.` for the other environments) in `config/credentials.yml.enc`. Specs use their own fake value, `2026-10`, from `config/test_credentials.rb`. `web` and `worker` log the value at boot as `[shopify_context] Shopify Admin API version <version>`.

Shopify supports each version for a year. A request for a version it no longer supports is answered with the oldest version it still supports, and the `X-Shopify-API-Version` response header shows which one answered. The release that moves to 2026-10 changes no query and no mutation text: every field the app reads and writes exists, not deprecated, in 2026-10, and none was removed in 2026-04, 2026-07 or 2026-10. The membership line item now sends its price as `originalUnitPriceWithCurrency` (amount and `CAD`, as the locker and job order line items already do), in place of the deprecated `originalUnitPrice`. The amount charged does not change, because the store's currency is CAD.

Order:

1. Deploy the release with the current credential. It works on the current version and on 2026-10.
2. Then change the credential: `bin/rails credentials:edit`, set `api_version: "2026-10"` under `production.shopify` (and under `staging.shopify` and `development.shopify`), save, and deploy again so `web` and `worker` restart with it. The value must be one the `shopify_api` gem lists in `ShopifyAPI::AdminVersions::SUPPORTED_ADMIN_VERSIONS`; any other value makes the Shopify setup fail at boot, and every Shopify call then fails with `ShopifyContext::NotConfigured`.
3. Check the boot log line in both containers (`docker compose -f docker-compose.production.yml logs web worker | grep "Shopify Admin API version"`) and pay one test draft order.

To go back, set the old value again and restart.

### Shopify store per environment

Only production and staging may contact the production Shopify store (staging shares it until it has a store of its own). Every Shopify request is built by `Payments::ShopifyAdapter.admin_client`, which in any other environment (development, test) refuses the production store before it builds a client and raises `ShopifyContext::ProductionShopRefused` (a `ShopifyContext::NotConfigured`), so no request leaves the process. The production store's name is `ShopifyContext::PRODUCTION_SHOP`, and the environments that may reach it are `ShopifyContext::PRODUCTION_SHOP_ENVS` (production and staging). The homepage collections are read from the store that `credentials.<env>.shopify.shop_name` names, so they follow the same rule.

An environment whose credentials name the production store (`shopify.shop_name`) therefore fails every Shopify call with that error: checkouts, draft sweeps and checks report it, and the homepage shows no store collections. To work with Shopify in development, point `credentials.<env>.shopify` at a development store (`bin/rails credentials:edit`: its own `shop_name`, `password`, `api_key`, `api_version` and `webhook`), or remove the `shopify` section, in which case every call fails with `NotConfigured` and nothing is sent. Specs never read these credentials: they use a fake shop and stub Shopify with WebMock.

### Deploy step: WebP picture variants

Pages show uploaded photos and avatars through Active Storage variants (`app/models/image_variants.rb`), saved as WebP; an animated GIF keeps its frames. JPEG, PNG, WebP and GIF uploads are resized; any other type is served as uploaded. The uploads themselves are not changed.

The release changes every variant's settings, so every variant is made again the first time a page asks for it after the deploy. That is a one-time CPU and storage cost in `web` (variants are made inside the request that first serves them), spread over the first views of each page; the first view of a photo-heavy page is slower. The variants of the previous release stay in storage, unused, together with their `active_storage_variant_records` rows. The image's libvips (Alpine `vips` 8.18) saves WebP and loads GIF; it has no HEIC loader, and HEIC uploads are served as uploaded.

### Deploy step: learning packages sent again

Between 26 August 2026 and this release, a SCORM package chosen in a module's edit form was stored but not unpacked: a replaced package went on showing its old content while the module counted as ready. The release does not repair those modules by itself. After the deploy, list the modules whose package was uploaded since then and is newer than their last status (reads only, in a console):

```ruby
LearningModule.joins(scorm_package_attachment: :blob)
              .where(active_storage_blobs: { created_at: Time.zone.local(2026, 8, 26).. })
              .where("scorm_status_changed_at IS NULL OR scorm_status_changed_at < active_storage_blobs.created_at")
              .map { |m| [m.id, m.title, m.scorm_status] }
```

For each one that is `ready`, an admin opens the module's edit form, chooses the zip again and saves. One that shows "SCORM Extraction Stalled" or a failed extraction only needs "Retry extraction".

### Deploy step: retired single sign-on sites

The release that removes the rooms (`rooms.makerepo.com`), print (`print.makerepo.com`) and wiki server (`wiki-server.makerepo.com`) entries from the SAML service providers in `config/initializers/saml.rb` needs no manual step. Those sites are retired; a sign-in or logout request from one of them is now refused with 403, like a request from any unknown site. `GET /saml/wiki_metadata`, which served the wiki server's metadata from `config/saml/wiki_metadata.xml` or `public/assets/metadata.xml`, is gone, so neither file is read any more; a copy left on the host does no harm and can be removed by hand. The staff-only refusal page used only by the wiki server is gone too. The wikis, the language wikis and the Wiki.js sites are unchanged.

The rake task `update_wiki_users:run`, which synced wiki groups through the wiki server, is gone too; nothing scheduled it. The `wiki` `api_key` entry in the Rails credentials is no longer read and can be removed later.

### Deploy step: change history of member accounts

The release that creates `admin_changes` (migration `20261220200000`) needs no manual step; `web` runs it on boot. The migration only creates the table; nothing is backfilled, so the history starts at the deploy. The older `[ROLE_CHANGE]` log lines are still written beside it.

What is recorded, one row per change, in the same transaction as the change (a refused or rolled-back change leaves no row, and a change that alters nothing, such as setting the same role or spaces again or a repeated deactivation, leaves none either): role changes (the admin roles page, the staff spaces form, `/api/v1/users/:id/role`), staff space assignments (the spaces added and removed, each with the name it had then), deactivation and reactivation, admin lock and unlock (only when the lock actually changes), account deletion and restore, booking access approvals, declines and revokes (request id), custom membership grants and revokes (membership id, days), and certification demotions and restores from the admin demotions page (certification id). Each row names the member, who made the change (empty for a change made from the console or by the system) and when. The details hold ids, changed values and space names, never names of people or other personal data, except the flag texts described below. Rows are never edited by the app.

Not recorded: renames and email changes (they would put personal data in the history), RFID card changes, program memberships, a trainer removing a trainee's certification from a training session (the certification itself keeps who and why), deleting a demoted certification, and memberships granted by a payment.

Where to see it: the admin user page lists the member's latest 20 changes with a link to all of them; "Change history" on the admin home page (`/admin/change_history`) lists every change, newest first, 25 a page, filtered by kind of change and by who made it. Admins only.

Retention: kept indefinitely until the maintainers decide otherwise. A member's rows stay when the account is deleted (accounts are only hidden), and the foreign keys refuse a hard delete of a user who has history.

Verify afterwards (read only): `SELECT action, count(*) FROM admin_changes GROUP BY action;` grows as admins work.

Rolling back refuses while the table holds any row, so no history is lost; export it first if a rollback is ever needed.

Corrections of approved volunteer hours are recorded here too. Migration `20261223100000` only swaps the check constraint on the action so that it allows them; it needs no manual step. Rolling it back refuses while any correction is recorded.

Flags added to and removed from an account are recorded here too, with who did it. Unlike the other rows these hold free text, the text of the flag as staff typed it (clearing all flags makes one row that lists them), and it stays in the history after the flag is removed; only admins can read it. A certification demotion keeps its own row and is not listed again as a flag. Nobody can remove a flag from their own account with the flag buttons. An admin who restores their own demoted certification still takes that sentence out of their flags, recorded as the restore. Migration `20261224100000` only swaps the check constraint on the action so that it allows the two new ones; it needs no manual step. Rolling it back refuses while a flag change is recorded.

### Audit of paid Shopify orders the app did not record

`bin/rails "shop_orders:audit_unapplied[2025-09-01]"` is a read-only check, run by hand. The date is optional (default `2025-09-01`, from the start of that day in the app's time zone). It lists the Shopify orders whose payment is paid or partially refunded, processed since that date, and, for each tracked kind an order is for (read with the same tag and line-item rules as the webhook inbox), looks for the app's record. References come from the order's own `makerepo` metafields, the same lookup the inbox makes for a delivery that names no draft order; each printed line says where its reference came from.

- membership: the membership its reference names is `paid` (or `revoked` after being paid). An order without a reference counts when the customer's account holds a paid or revoked membership of the tier each line item names, made no more than one term of that tier before the start date, that no other order references. Rows and orders are paired one to one, closest in time first (a checkout marked paid later keeps its old creation time, so there is no closer bound). This match is by user and tier only: a membership staff granted by hand in the same period can still stand for an order that was never applied. Check the `recorded ... (membership of tier)` lines by hand when in doubt.
- locker: a `locker_payments` row carries the order id. A rental with payment rows for other orders only is listed; only a rental with no payment rows at all counts by its `paid_at`.
- CC Money: one `cc_moneys` row per CC line item for the buyer (their account or purchase email), made from one day before to seven days after the order, paired one to one, closest in time first. `cc_moneys` rows carry no Shopify order id, so every CC line is a best-effort match and says so: check those by hand.
- job order: the job order its marker tag names was ever Paid or Picked-Up (its status history).

It prints a header with the scope, one line per order kind with no record (order name and id, kind, date, amount, the record it points at, and the status of its `processed_orders` row, or `none`), one `recorded` line per order kind it found a record for (with the id of that record and the rule that matched, so it can be checked), then how many orders were listed with the oldest and newest order dates, and a count per kind and per rule that found a record. A date range that does not match the requested start points at a wrong filter. It prints ids, never emails.

Not covered: cash orders that staff fulfilled without marking them paid (the inbox applies their locker part from the `orders/fulfilled` delivery). Check those in Shopify; the header repeats this.

It writes nothing: the database is read with writes refused, and Shopify only gets the order listing query, about ten orders a page, waiting between pages as long as Shopify's query cost answer says. It stops with an error if Shopify answers with errors or says more pages follow without a cursor. Running it twice prints the same report for the same data.

Shopify lists orders older than 60 days only to an app with the `read_all_orders` scope; without it the audit sees the last 60 days only, which the printed date range shows. The lines are input for an owner decision; the task corrects nothing.

### Queue dashboard

The queue dashboard (Mission Control Jobs, `/solid_queue`) is part of the admin area: it opens for a signed-in admin, linked as "Background jobs" in the admin area menu. Its controllers inherit `AdminAreaController` (`config.mission_control.jobs.base_controller_class` in `config/application.rb`), so a guest is sent to sign in and back, and staff and other users are sent to the home page. Its own HTTP basic password is turned off in every environment (`http_basic_auth_enabled = false`), so the `mission_control` entries `http_basic_auth_user` and `http_basic_auth_password` in the credentials are no longer read; they can be removed from each environment's credentials later.

### Integrations health page

`/admin/integration_health` (admins only; "Integrations health" in the admin area's General menu and on the admin home page) shows, for each outside service and background duty, whether this environment has it set up and when it last worked. It reads the app's own tables and configuration only: it never contacts Shopify, GitHub or Google, and it shows a credential as set or missing, never its value. Each check is a small class under `app/models/integration_health/` that holds its thresholds, or calls the model scopes that hold them (`ProcessedOrder.stranded`/`.retrying`, `Help.given_up`/`.retrying`, `GoogleCalendar::PendingChange.given_up`/`.retrying`). A hint that sends the admin to the queue dashboard links it. Levels: green (working), amber (needs a look), red (failing), grey (not configured in this environment).

- **Shopify** (`ShopifyOrders`): grey while an Admin API credential (`credentials.<env>.shopify`) is blank. Red without the webhook secret (every webhook is refused), while an order is failed (re-run it with `rake shop_orders:reapply[ID]`), or while an order has waited over two hours (`ProcessedOrder::STRANDED_AFTER`: dispatcher or workers down). Amber while an order waits for a retry after a failed run (attempts counted and an error recorded; an order running its first attempt is not counted). Shows the API version and when the last `orders/paid`, `orders/fulfilled` and `orders/cancelled` delivery arrived.
- **Help requests (GitHub)** (`HelpFiling`): grey without `credentials.<env>.github.ceed_issues`. Red when a request sent in the last 30 days was given up after its resends (file it by hand from the team mail). Amber while a request is still unfinished 15 minutes after it was sent.
- **Google Calendar** (`CalendarChannel`): grey without the service account key. Red with no live push channel (run `google_calendar_webhook` from the queue dashboard's recurring tasks) or when a change was given up (save the event again to resend it). Amber while a change is being resent, or when the live channel expires before the next scheduled run of `google_calendar_webhook` (read from `config/recurring.yml`), or when this environment does not schedule that task.
- **Design Day sheet** (`DesignDaySheet`): grey without the Google Sheets API key or a sheet on the current design day. Amber with no cached copy: the copy is fetched only when the Design Day app asks and is kept a day, so this may only mean nobody opened the app.
- **Mail** (`MailDelivery`): grey when mail goes by SMTP without `credentials.<env>.smtp.amazon_ses`. Red in staging without a redirect address (staging then sends nothing). Amber while a mail delivery job has failed. The last mail sent is the newest finished delivery job, which the queue keeps for a day; the app keeps no other delivery log.
- **Workers** (`Workers`): red when the worker, the dispatcher or the scheduler has no heartbeat in the last five minutes (restart the `worker` container). Grey where jobs do not run on Solid Queue (development).
- **Failed jobs** (`FailedJobs`): red when a job failed in the last day, amber when only older failures are left (they are discarded after 30 days).
- **Scheduled tasks** (`RecurringTask`, one row per task of `config/recurring.yml` for this environment): red when two or more runs due over ten minutes ago were not started (the scheduler is down) or when the last run of the day failed; amber when one run was not started (a deploy restart skips one). The queue keeps a run's record for a day after it finishes, so a weekly or monthly task shows green with no recent run; an older failure still shows under Failed jobs.

### Failed and stuck jobs

Background jobs send no alert mail. Admins review failed and stuck jobs in the queue dashboard (Mission Control, `/solid_queue`):

- a failed execution shows its job class, queue, error and backtrace, and is retried or discarded there;
- a scheduled execution still waiting long after it was due means the dispatcher is not running (check the `worker` container);
- a claimed execution running for much longer than usual is probably hung.

A failed execution stays in the dashboard until someone retries or discards it. The `settings` rows `job_alert:*` left by the old job alert mails are kept; nothing reads them any more.

### Bulk mail tasks run by hand

`rake "update_profile:send_emails"` (profile update request, once per year, BCC groups of 498) and `rake confirmed_users:remind` (confirmation reminder, once per day, one user at a time) record their progress in the `settings` table, so running one again in the same period mails nobody and an interrupted run continues where it stopped. Each task prints how many groups or users it mailed. See [sign-up](flows/sign-up.md) and [profile and account deletion](flows/profile-and-account-deletion.md).

- The row is `bulk_mail:<task>:<period>` (`bulk_mail:update_profile:2026`, `bulk_mail:confirmed_users_remind:2026-11-06`). Its value is the id of the last user handled, or `done`. Rows are tiny and never pruned.
- `FORCE=1` starts the period over and mails everyone again, including people a live run already mailed. Do not run it while another run of the same task is still going.
- A run stopped with Ctrl-C or SIGTERM, or one that raised an error, hands its current claim back, so the next run repeats that user (`confirmed_users:remind`, one user at a time) or group of up to 498 (`update_profile:send_emails`). This is best effort: a run killed outright (SIGKILL, a crash, power loss) leaves its last user or group marked as sent. If handing the claim back fails too (database down, a second signal), the original error is still the one raised; the failure is reported through `Rails.error` with the key and claimed id, and the task prints the `Setting.set(...)` line that resets the row so that user or group is retried. To resume instead of using `FORCE=1`, look at the row (`Setting.find_by(key: "bulk_mail:update_profile:2026")` in a console) and set its value to the id of the last user who really got the mail, for example `Setting.set("bulk_mail:update_profile:2026", "12345")`; to start over, delete the row or set it to empty. A value that is neither a number nor `done` makes the task stop with an error.

### Backfilling the CDEL report

The report mailed on the 1st covers the month just ended. A month is mailed once: a run first claims `cdel_report_sent:YYYY-MM` in the `settings` table (value `claimed:<time>`), sends the mail, and then sets the value to `sent`, so a second run of the same month (the scheduled task run again, or the commands below) mails nothing. A run whose delivery fails hands its claim back and can be repeated. A run killed in the middle (worker stopped, crash) leaves its `claimed:` value; runs started within 30 minutes skip the month, and after that the next run takes the claim over and sends it (if the crash came right after the mail was sent, the month is mailed twice). To clear a stuck claim at once, run `Setting.where(key: "cdel_report_sent:2026-10").update_all(value: nil)` in a console, then repeat the run. To mail a month that was missed, give the month as `YYYY-MM` (not later than the current month); to mail a month again that was already sent, add `FORCE=1`. Each run sends one mail:

```
docker compose -f docker-compose.production.yml exec web bin/rails "reports:send_cdel_report_to_sharepoint[2026-08]"
docker compose -f docker-compose.production.yml exec web bin/rails "reports:send_cdel_report_to_sharepoint[2026-09]"
docker compose -f docker-compose.production.yml exec web bin/rails "reports:send_cdel_report_to_sharepoint[2026-10]"
docker compose -f docker-compose.production.yml exec -e FORCE=1 web bin/rails "reports:send_cdel_report_to_sharepoint[2026-10]"
```

The last line mails October again even though it was sent.

From a console, `CdelReportJob.perform_later(month: "2026-08")` does the same, and `force: true` mails the month again.

### Backfilling the popular hours

While the hourly task did not run, the popular hours stopped changing. To catch up, run once, with the start and end in the application time zone (the end is optional and never later than the last full hour before now):

```
docker compose -f docker-compose.production.yml exec web bin/rails "popular_hours:backfill[2026-08-30T21:00]"
```

For each hour in the range it takes the sample the hourly task would have taken at minute 50, counting only the sessions present at that moment, and folds it into the running means the same way. Before changing anything it writes the current rows to `tmp/popular_hours_snapshot_<time>.json` and prints the path, then prints the hours sampled, the rows changed and the hours skipped. Hours the hourly task has already recorded are skipped. The range is recorded, and a range overlapping one already backfilled is refused.

The backfill and the hourly task take the same database lock, so an hourly run that starts while the backfill is running waits for it (a few minutes for two months) and then records its hour as usual; nothing is counted twice. Start it just after minute 50 to avoid the wait.

The snapshot lives in the `web` container's `tmp/`, which is replaced on the next deploy, so copy it out straight away:

```
docker compose -f docker-compose.production.yml cp web:/rails/tmp/popular_hours_snapshot_<time>.json .
```

To undo the backfill, put the rows back exactly (this also clears the recorded range). Copy the snapshot back in first if the container has been replaced (`docker compose … cp ./popular_hours_snapshot_<time>.json web:/rails/tmp/`):

```
docker compose -f docker-compose.production.yml exec web bin/rails "popular_hours:restore_backfill[tmp/popular_hours_snapshot_<time>.json]"
```

Restoring returns the rows to how they were at the snapshot, so it also drops any samples the hourly task folded in since.

### Pending membership duplicates

Older data can hold more than one pending membership (an open checkout) for the same member and tier. `bin/rails memberships:pending_duplicates` deals with them in two modes, `bin/rails memberships:restore_duplicate_closures` puts closed rows back, and the unique index that keeps duplicates from coming back (`index_memberships_on_pending_user_and_tier`, migration `20261116120000`) can only be built once they are gone.

What `memberships:pending_duplicates` does:

- **Without an argument (dry run)** it lists each member and tier pair with more than one pending row: the number of rows and their ids, then one line per row with its created and last updated time, the Shopify draft id stored on it (or none) and whether it is the row kept or a row to close. The kept row is the one checkout serves: the oldest pending row (lowest id), whose draft is the payment link the member holds. Every other row is closed. A listed row that no longer exists is reported and skipped. It changes no row and calls no outside service.
- **With `[apply]`** it closes each extra row in turn: it checks the row's Shopify draft, deletes it (a draft already gone counts as closed), then marks the row `failed` and writes a row to `membership_duplicate_closures` (the membership, the kept membership, the draft id, the status and `updated_at` the row had before, and its `updated_at` right after). No row is deleted. A draft that is paid is never deleted and its row is never marked: the run stops there, naming the membership, and the payment is applied as usual. An extra row whose draft any other membership row also holds (the kept row or another member's) is left alone and reported as `changed`. So is a row the member uses again while it is being closed, and Shopify keeping a draft payable is reported as `open`; any of these makes the task exit non-zero. Apply refuses, changing nothing, unless `CONFIRM_MAX_DELETES` is at least the number of rows to close (the dry run prints that number). It is safe to run again: rows already closed are no longer pending and are skipped.

Order of operations on production (the index release fails to boot while any duplicate remains, see "Deploy"):

1. Deploy the release that adds the tasks and `membership_duplicate_closures` (migration `20261115150000`, a new table only). The unique index migration must not be in this release.
2. Dry run: `docker compose -f docker-compose.production.yml exec web bin/rails memberships:pending_duplicates`. Note the number of rows to close.
3. Maintainers review the list. Check each draft to close in Shopify: one that is paid is settled by hand first.
4. Apply: `docker compose -f docker-compose.production.yml exec -e CONFIRM_MAX_DELETES=<rows to close> web bin/rails "memberships:pending_duplicates[apply]"`. It ends with `outcomes: closed <n>`. If it stops or reports a row, settle that row and run it again.
5. Run the dry run once more. It must say that no member and tier pair has more than one pending membership. This read-only query must return 0 rows: `SELECT user_id, membership_tier_id FROM memberships WHERE status = 'pending' GROUP BY 1, 2 HAVING count(*) > 1;`
6. Only then deploy the release with the unique index migration. If a duplicate remains, the migration stops with a message naming the task and changes nothing. Its `down` only drops the index. From that release the model also refuses a second pending membership for a member and tier with a validation error.

Steps 1 to 5 have been done on production: the last dry run there found no member and tier pair with more than one pending membership. So the release that ships the unique index migration (`20261116120000`) needs no manual step; `web` builds the index (concurrently) on boot. As a check before that deploy, the read-only query in step 5 should still return 0 rows. If a duplicate pending row appears before the deploy (before this release nothing in the database refuses one), the migration stops, builds no index and changes no row, and lists each member and tier pair with its membership ids and the task to run. Since `web` runs it on boot, the new `web` does not start and the site stays down (see "Deploy"): put the old image back, run steps 2 to 5 for the listed pairs, then deploy again.

The rake task that merged duplicate user accounts (`users:merge_duplicates`) has been retired: unique indexes on `lower(email)` and `lower(username)` (`index_users_on_lowercase_email`, `index_users_on_lowercase_username`) make duplicate accounts impossible. Closures it recorded, if any, can still be put back with the restore task below.

To put closed rows back: `bin/rails memberships:restore_duplicate_closures` lists every closure not restored yet and what a restore would do; `docker compose -f docker-compose.production.yml exec -e CONFIRM_MAX_RESTORES=<rows listed> web bin/rails "memberships:restore_duplicate_closures[apply]"` sets each row's `status` and `updated_at` back to the recorded values (the draft id was never changed) and stamps the record's `restored_at`. Apply refuses, changing nothing, unless `CONFIRM_MAX_RESTORES` is at least the number of rows listed. **Restored rows are exactly as before, `updated_at` included, so the stale checkout expiry (`membership_expiry`, once it is turned on) treats them as it would have without the closure: a restored row older than a week is expired by its next run. The Shopify draft stays deleted: the next checkout for that row makes a new one.** Each restore holds the member's row lock, the lock checkout takes, so a purchase at the same moment waits rather than racing it. A row that changed since its closure is refused (`changed`); so is one whose member and tier already hold a pending row once the unique index exists (`blocked`: drop the index first, or close the kept row), and one whose membership no longer exists (`gone`). Any of these makes it exit non-zero and changes nothing for that row. It is safe to run again, and a restored row can be closed again later (a new record is written). The record table has no foreign keys, so a record is kept when a membership is deleted with its user (accounts are only hidden when deleted). Rolling back migration `20261115150000` refuses while the table holds any row.

### Like and vote counters

`repositories.like` and `comments.upvote` are stored numbers that `Like.give`, `Like.take_back`, `Upvote.cast`, `Upvote.switch` and `Upvote.retract` change together with the row; they should equal the number of likes of the repository and the upvotes minus the downvotes of the comment. Older rows can differ (a like or vote removed or moved by a console command or a user merge did not always move the counter). To see the differences, which changes nothing, then to correct them (owner step, run when the site is quiet and check the list first):

```
docker compose -f docker-compose.production.yml exec web bin/rails counters:recount
docker compose -f docker-compose.production.yml exec web bin/rails "counters:recount[apply]"
```

Applying locks each row that differs, counts its likes or votes again inside that transaction, sets the counter to that number and adds a row to the `counter_recount_corrections` table (table, row id, column, old value, new value, run time). That table is the permanent record of the old values and is only ever added to. A CSV of the same changes is also written to `tmp/counter_recount_<time>_<random>.csv` in the `web` container as a convenience (never overwritten, replaced on the next deploy; copy it out with `docker compose -f docker-compose.production.yml cp web:/rails/tmp/<file> .` if wanted). Running the list again afterwards shows nothing. To undo, set each counter back to `old_value` from `counter_recount_corrections` for the run. No like, vote, repository or comment is changed or removed. The migration that creates the table only adds it; `down` drops that table.

## Job order chat: extra notification recipients

Every chat message on a job order is emailed, one email per person, to the order's owner, its assigned staff and everyone who has posted in that chat (never to its author). Besides those, the setting `chat_message_extra_recipients` lists extra people who are mailed about every message: user ids and plain email addresses, separated by commas, spaces or new lines. Until the setting is saved it holds the users who were always mailed (`25,1607`). In a Rails console:

```ruby
Setting.get("chat_message_extra_recipients")                       # nil means the default is in use
Setting.set("chat_message_extra_recipients", "25, 1607, desk@example.com")
Setting.set("chat_message_extra_recipients", "")                    # nobody extra
```

The change applies to the next message. A user id that no longer exists is skipped.

## Google Calendar: owner of imported events

The Google Calendar sync turns room events into bookings owned by the user whose email is the event creator's. When the creator has no account (or the event has no creator), the owner is the user whose email is in the setting `google_calendar_fallback_email`, else in the `GOOGLE_CALENDAR_FALLBACK_EMAIL` environment variable of the `web` and `worker` containers. The setting is optional, and there is no built-in address. Without it (or when the address names no user), a new event from an unknown creator is imported with no owner: the booking still blocks the room and appears in the booking admin panel with an empty owner cell, but the room calendar does not show it. A booking that already has an owner keeps it when its event syncs again and resolves to nobody; the owner changes only when the sync resolves an account (the creator's, or the fallback). In a Rails console:

```ruby
Setting.get("google_calendar_fallback_email")                      # nil or "" means the environment variable, then nobody
Setting.set("google_calendar_fallback_email", "bookings@example.com")
```

A change applies to events created or changed after it: each sync of an event from an unknown creator then gives its booking the configured account. Nothing needs to be run on deploy.

## Deleted repositories and their files

Deleting a repository hides it (`repositories.deleted`); nothing is removed, and an admin can restore it from the admin page "Deleted Repositories". The photos and files of a hidden repository stop being served by the site (Active Storage links answer 404, except to a signed-in admin), but hiding is not a purge. Copies already cached by a browser or a CDN (proxy responses are public with a very long lifetime) and storage-service links already issued (valid for about five minutes) stay usable until they expire. The stored files stay in the storage service until someone removes them on purpose; the application never does so for a hidden repository. `repositories.hidden_reason` records why a repository is hidden (0 deleted by the owner or a member, 1 by an admin, 2 because its owner's account was deleted); restoring an account brings back only reason 2. Rows hidden before the column existed have a NULL reason and are treated as deleted on purpose, so only an admin restores them from "Deleted Repositories". If a file has to disappear for good, that is a separate manual step on the storage service and a CDN purge.

## Repository zip cache

Repository downloads are cached as zips in `tmp/repository_zips`. The cache is limited by `REPOSITORY_ZIP_CACHE_MAX_BYTES` (default 5 GB), the filesystem keeps `REPOSITORY_ZIP_MIN_FREE_BYTES` free (default 5 GB), and a zip larger than `REPOSITORY_ZIP_MAX_CACHED_ZIP_BYTES` (default 1 GB) is streamed instead of kept. An hourly job trims the cache (least recently used first) and removes partial zips older than an hour. Everything in `tmp/repository_zips` can be deleted at any time; zips are rebuilt on demand.

The cache lives in the `repository_zips` Docker volume (`staging_repository_zips` on staging), mounted at `/rails/tmp/repository_zips` in both the `web` and `worker` services, so it survives deploys and the hourly job manages the same files the web service writes. Emptying it is safe: `docker compose -f docker-compose.production.yml exec web sh -c 'rm -f /rails/tmp/repository_zips/*'` (or remove the volume). `df` inside the container measures the host filesystem behind the volume. If the free space cannot be read (unexpected `df` output) a request applies only the size cap, the problem is reported, and the hourly job evicts nothing that run.

## Help requests

A help request (the web help form, `PUT /send_email`, `POST /api/v1/support_requests`) is saved as a `helps` row and the request answers at once. `HelpFilingJob` then queues the mails and opens the GitHub issue. Each step is done once: the run first claims it on the row (`mailing_claimed_at`, `filing_claimed_at`) in one update, does it with no transaction or lock open, and only then records it (`mailed_at`, and `filed_at` with `gh_issue_number`). A step that fails gives its claim back; a claim left by a run that died is taken again after 5 minutes (`Help::CLAIM_TIMEOUT`). A run records or gives back only the claim it took, so a run that outlived the timeout leaves the newer run's claim alone (a step it did anyway is reported as "done after its claim was taken over": look for a second issue or set of mails); when a claim cannot be taken, the run reads the step from the row, so a step another run finished counts as done. The GitHub calls wait at most 5 seconds to connect and 20 seconds for each answer (`GithubIssuesService::CONNECTION_OPTIONS`). Octokit's retry middleware retries only GET, HEAD, PUT, DELETE and OPTIONS, so the two POST calls of a step (the installation token and the issue) are not retried: a step takes at most about 50 seconds.

Retry budget: a job runs at most 3 times (`HelpFilingJob::ATTEMPTS`, a growing wait between runs, the last failure reported). The recurring task `help_filing_sweep` (`HelpFilingSweepJob`, every 15 minutes) queues the job again for every row that is not filed or not mailed and has not changed for 15 minutes: a row whose job could not be queued when it was saved (that failure is reported and the sender still sees success), and a row whose job gave up. Each row is queued again at most 6 times (`Help::MAX_RESENDS`, about an hour and a half), so a request makes at most 21 GitHub calls. The sweep after the sixth resend reports a row that is still unfinished, once, and leaves it for staff; a row that one of the resends finished is never reported. Running the sweep twice queues nothing twice. A run that stops between GitHub's answer (or the mail insert) and the row update repeats that step after the claim times out: a second issue or a second set of mails is possible in that case only.

In a console:

```ruby
Help.unfinished                                 # not filed or not mailed yet
Help.unfinished.where("resends > ?", Help::MAX_RESENDS) # given up and reported
HelpFilingJob.perform_now(help_id)             # file and mail one now (does only what is missing)
```

Rows saved before this change were handled by the request that saved them: the migration sets their `filed_at` and `mailed_at` to their `created_at`, and they have no `source`, which the sweep also skips, so it never files or mails them. Rolling the code back leaves the new columns in place; a request saved by the new code and not yet filed then stays unfiled (old code has no job for it): check `Help.unfinished.count` is 0 before rolling back. Rows from that time with an empty `gh_issue_number` are requests whose GitHub issue failed; the sender was told so. Nothing deletes help rows.

### Deploy step: type of help request

Migration `20261222100000` (`AddTypeOfRequestToHelps`) adds the nullable column `helps.type_of_request` (no default, no backfill) and the check `helps_type_of_request_check`, which allows NULL, `General question`, `Technical issue`, `Feature request` and `Other`. It changes no row: requests saved before it keep no type. Lock waits are capped at 5 seconds. `web` runs it on boot; no manual step. Verify afterwards (read only): `SELECT count(*) FROM helps WHERE type_of_request IS NOT NULL;` is 0 until a request is sent from the help page.

Rolling back refuses while any request has a type, naming the count; export those values first. Rolling the code back alone leaves the column in place, unused. Help mails queued with a type by the new code fail on the old code: let them finish first, or retry them in the queue dashboard (`/solid_queue`) once the new code is back.

## Interface components

Repeated interface pieces are ViewComponents (`view_component` gem) in `app/components/`, named `<Thing>Component`. The directory is autoloaded like the other `app/` directories.

- A component's Stimulus controller lives in `app/javascript/controllers/`, named after the component (for example `key_request_deny_form_controller.js`), because the controller index only loads files under that directory. Its scoped CSS goes in a partial under `app/javascript/stylesheets/` imported by `application.scss`.
- Component specs live in `spec/components/` and get `type: :component`, the ViewComponent test helpers and Capybara matchers from `spec/support/view_component.rb`.

## Programs unique index

The release that adds `index_programs_on_user_id_and_program_type` makes the database refuse a second row for the same user and program (Development, Volunteer, Teams). The migration first checks for existing duplicates; if any exist it changes nothing and stops with a message listing the user and the ids of the duplicate rows, to be settled by hand before running it again. The 2026-11-04 backup had none. It builds the index concurrently, and `down` only drops the index and keeps every row. Joining a program (`Program.join`) is an insert that does nothing when the row exists and does not name the index, so code that runs before the migration (for example the `worker` container) still works.

## University programs import

Admins update the programs offered on the sign-up and profile forms by uploading a csv (columns `program,level,faculty,department`; the shipped file is `lib/assets/programs.csv`) on the admin University Programs page. The import never deletes rows. A program is identified by program, level and faculty: new ones are added, a changed department is updated in place, a retired program the file lists again is brought back, and active programs missing from the file are marked inactive (`uni_programs.active`) so the forms stop offering them while users' stored programs and `User#department` keep working. The whole file is applied in one transaction under a table lock; uploading the same file again changes nothing. The page reports how many programs were added, updated, restored and retired.

The release that adds `uni_programs.active` and `index_uni_programs_on_program_level_faculty_active` (unique over program, level and faculty, for active rows) marks the second copy of a row that is identical in every column inactive (the 2026-11-01 backup holds one such pair, "Microprogram Anthropocene"); it never removes or edits a row otherwise. If two rows share program, level and faculty but differ in department, the migration stops with a message listing them and changes nothing else; settle those by hand and run it again. `down` drops the index and the column and keeps every row; programs retired by imports after the release then look active again to the old code, because the flag is gone (the rows are kept). The admin University Programs page lists retired programs in a read-only "Retired programs" section.

## Volunteer task joins: one joined row per user and task

The release that adds `index_volunteer_task_joins_on_task_and_user_when_joined` (unique over task and user, for rows whose state is `joined`) makes the database refuse a second joined row for the same user and task, which the model validation could not guarantee for two simultaneous joins. Ended rows (completed, left, removed) are history and may repeat. A join that loses such a race gets the same message as the validation ("User is already on this task"). The migration needs no manual step; `web` runs it on boot. It first looks for (task, user) pairs with more than one joined row. If exactly one pair has exactly two, it ends the newer of the two (by created_at, then id): the row is kept with the state `removed`, `active` false, `state_changed_at` set and no actor, and its state before is written to `volunteer_task_join_duplicate_endings` (one row per change: join id, kept join id, old state, old `active`, old change time and actor, old `updated_at`, `restored_at`). The 2026-11-01 backup holds exactly that one pair (joins 301 and 302; 302 is ended). If any other joined duplicates exist (more than one pair, or a pair of three), the migration stops, lists the ids and changes nothing; settle them by hand and run it again. Running it again changes nothing. `down` drops the index first, then puts every recorded row back exactly as it was (only if it is still in the state the migration gave it) and marks the record restored. The record table is kept on `down`.

The release that adds `index_design_days_single_row` makes the database hold at most one `design_days` row, so two simultaneous first visits to the Design Day settings can no longer create two (the second visit now reads the first one's row). `web` runs the migration on boot. If `design_days` already has more than one row the migration stops, changes nothing and lists the ids; decide which row to keep and resolve the rest by hand, then deploy again. `down` only drops the index and keeps every row.

The release that makes `printer_sessions.printer_id` NOT NULL (migration `20261113100000`) needs no manual step; `web` runs the migration on boot. It first counts printer sessions with no printer; if any exist it changes nothing and stops with a message naming the count. Decide by hand what those rows stand for, then deploy again; the migration never deletes or changes a session. The 2026-11-01 backup had none. It adds a check NOT VALID, validates it without blocking writes, sets the column NOT NULL and drops the check; each step waits at most 3 seconds for its lock and is retried. `down` makes the column nullable again and changes no row.

## Cache database

`Rails.cache` in production and staging is Solid Cache, and its entries live in a database of their own: `makerspacerepo_cache` in production, `makerspacerepo_cache_staging` in staging (`config/database.yml`, the `cache` entry; `config/cache.yml` names it with `database: cache`). It sits on the same Postgres server, with the same user and password, as the primary database, beside the queue and cable databases. Its schema is `db/cache_schema.rb` (one table, `solid_cache_entries`); its migrations, if any are ever added, go in `db/cache_migrate`. Development and test use an in-memory or null store and have no cache database.

Everything in it is throwaway: entries expire after at most seven days, the table is capped at 256 MB with the oldest entries going first, and emptying it (`Rails.cache.clear`) is safe at any time. It does not need a backup. The database backup (the script in the deploy user's home folder) dumps the primary database, so it needs no change, and it no longer carries cache rows.

### Deploy step: own cache database

No manual step. On the first boot of the new image, `web` runs `bin/rails db:prepare` (`bin/docker-entrypoint`), which creates `makerspacerepo_cache` and loads `db/cache_schema.rb`; later boots find it and leave it alone. The compose file connects as `postgres`, which may create databases. After the deploy:

- [ ] `docker compose -f docker-compose.production.yml logs web` shows `Created database 'makerspacerepo_cache'` once.
- [ ] Only `web` runs `db:prepare`; the `worker` does not. If the worker started before `web` created the cache database, its first jobs ran without a cache (Solid Cache reports the error and carries on; a locker draft-status alert may have been skipped once). Restart the worker after `web` is up: `docker compose -f docker-compose.production.yml restart worker`.
- [ ] The worker depends only on `db`, so the old worker can still write cache entries to the primary table while the new `web`'s `db:prepare` drops it. Solid Cache reports and swallows those errors: a few cache operations fail, and no data is lost.
- [ ] In a console, `SolidCache::Entry.connection_db_config.database` is `"makerspacerepo_cache"`, and `Rails.cache.write("deploy-check", 1)` then `Rails.cache.read("deploy-check")` returns 1 (`Rails.cache.delete("deploy-check")` afterwards).

The cache starts empty, so the first page loads after the deploy rebuild their fragments and fetch imported calendars again. Rehearsed on a copy of the 2026-11-14 backup: the cache database was created and loaded, the primary schema dump and the row count of every primary table were the same before and after, and a cache write and read went to the new database.

The old `solid_cache_entries` table in the primary database (created by `20261031000002`) is dropped by migration `20261115100000` in the same release (owner approval 2026-11-15). Its rows were cache only and are not kept. Rolling that migration back recreates the table empty, with the same columns and indexes.

Rollback: first roll back `20261115100000` (`bin/rails db:migrate:down:primary VERSION=20261115100000`) so the primary table exists again (empty), then remove the `database: cache` lines from `config/cache.yml` (production and staging) and deploy. `Rails.cache` then uses the primary table again, starting empty. The `cache` entry in `config/database.yml` and the cache database can stay; drop the database by hand only if it is not wanted. An older image cannot do this by itself: its `config/cache.yml` points at the primary table, and it lacks `20261115100000`, so it cannot roll that migration back. To roll back by redeploying an older image, first run `bin/rails db:migrate:down:primary VERSION=20261115100000` on the current image, then deploy the older one.

## Imported calendar (ICS) cache

The body of each imported calendar link (staff external unavailabilities, a space's open-hours and needed-staff calendars) is kept in Solid Cache (`Rails.cache`, the `solid_cache_entries` table of the cache database, see "Cache database") for an hour, so pages read a copy instead of waiting for other servers. The recurring task `imported_calendar_refresh` (`ImportedCalendarRefreshJob`, every ten minutes in production and staging) downloads each distinct link of the spaces and of current staff again, one at a time and never two runs at once; a link that fails does not stop the others. Saving links on the unavailabilities page or a space's page queues the same download for those links. While a link fails, its last good copy is shown until it is an hour old, and then the calendar counts as failed. While the downloads work, each run also keeps the parsed entries for another hour. Saving links forgets a remembered failure of them. A failed or empty download with no good copy is remembered for 11 minutes, so a page does not wait for the link again; the next run of the task asks again. A link with no copy (just saved, or an emptied cache) is downloaded by the page that needs it. The recurring task must be running for any of this to save page time, so restart the worker after a deploy that changes `config/recurring.yml`.

The body is encrypted with a key derived from the application secret (`secret_key_base`), and the cache key is a digest of the link, never the link (a private calendar link holds a secret); the job's arguments are record ids, and its log lines name a link's host only. To download every link now: `bin/rails runner "ImportedCalendarRefreshJob.perform_later"` (in the running containers), or `ImportedCalendar.refresh(url)` in a console for one link. Emptying the cache is safe at any time (`Rails.cache.clear`, or delete one entry with `Rails.cache.delete(ImportedCalendar.body_key(url))`). After the application secret is changed, copies made under the old secret cannot be read; a load that meets one reports it and downloads the link again. Nothing needs to be run on deploy.

## Staff space unique index

The release that adds `index_staff_spaces_on_user_id_and_space_id` (unique over user and space) needs no manual step; `web` runs the migration on boot. It makes the database refuse a second assignment of one staff member to one space. The migration first looks for duplicates; if any exist it changes nothing and stops with a message listing the key and the row ids. Settle those rows by hand (keep one, decide with the maintainers what happens to the others), then deploy again. The 2026-11-01 backup had no duplicates. The index is built concurrently, and `down` only drops the index and keeps every row. A repeated insert that hits the index raises `ActiveRecord::RecordNotUnique`; the staff assignment form looks the row up first, so a repeat is the normal outcome.

## Space names and space managers

The release with migrations `20261115130000` and `20261115130100` needs no manual step; `web` runs them on boot.

- `20261115130000` adds the unique index `index_spaces_on_lower_name` on `lower(name)`, so the database refuses two spaces whose names differ only in case (the model check is case-insensitive too). It first looks for names used more than once, ignoring case; if any exist it changes nothing and stops with a message listing each name and its space ids. Rename those spaces by hand, then deploy again. The table is small, so the index is built inside the migration's transaction. `down` drops the index and keeps every row.
- `20261115130100` makes `space_manager_joins.user_id` and `space_id` NOT NULL (the model requires both associations). It first counts rows missing either; if any exist it changes nothing and stops with a message naming the counts. Decide with the maintainers what those rows stand for, then deploy again; the migration never changes or removes a row. `down` makes both columns nullable again and changes no row.

The 2026-11-14 backup had 12 spaces with 12 distinct names ignoring case, and 13 space manager rows, none missing a user or a space. Run the two queries in "Before merging to master" on production before the merge.

## Kiosk sign-in log

Every kiosk sign-in or sign-out that changes something writes one row to `kiosk_sign_events` (actor, visitor, space, `sign_in` or `sign_out`, `created_at`) in the same transaction as the lab session change. A sign-in for someone already inside, an unknown visitor or space, and a request with neither action write nothing. Rows are append-only (the model refuses updates and deletes). They are kept one year: `KioskSignEventCleanupJob` (recurring `kiosk_sign_event_cleanup`, daily at 3:15am) deletes rows older than a year in batches with a relation-level delete; running it again deletes nothing more. The table is not read by Power BI. There is no page for it; read it from the Rails console, for example `KioskSignEvent.newest_first.includes(:actor, :visitor, :space).limit(50)`. The migration only creates the table, so it needs no manual step.

### Deploy step: Design Day floorplan previews

`GET /api/v1/design_day` sends `floorplan_preview_urls`, a WebP copy of each floorplan at most 1600 pixels on its longer side (Active Storage variant `:preview`, made with libvips, which the Docker image already has). Saving the Design Day admin form queues the previews (`ActiveStorage::TransformJob` on the `worker`). Floorplans uploaded before this release get theirs on the first request for each preview, which takes about half a second per plan. To make them ahead of the event, once after the deploy, in the `web` container: `bin/rails runner 'DesignDay.current.prepare_floorplan_previews_later'`. It is safe to repeat: a preview already made is skipped. No migration; the previews are new rows in `active_storage_variant_records` and new files in storage, and the original floorplans are not changed.

### Deploy step: Design Day sheet copy (Google Sheets API key)

`GET /api/v1/design_day/sheet` serves the Design Day app a cached copy of the Design Day sheet's tabs (`DD1`, `Other DD1`, `DD2`, `Other DD2`), read from the Google Sheets API at most once a minute for all visitors (`DesignDay::Sheet`, cached in Solid Cache; the last good copy is kept for a day and served when Google fails). It needs a Google API key with the Sheets API enabled, the same kind of key the Design Day app uses in the browser (`REACT_APP_GOOGLE_API_KEY`), restricted to the Sheets API. Set it in the production (and staging) credentials as `google_sheets.api_key`:

```yaml
production:
  google_sheets:
    api_key: <key>
```

or as the environment variable `GOOGLE_SHEETS_API_KEY` of the `web` container. Without a key the endpoint answers `503 sheet_unavailable` and the Design Day app reads the sheet from Google itself, as before, so the deploy order of the two apps does not matter. The sheet must stay readable by anyone with the link. Check after the deploy (read only): `curl -s https://makerepo.com/api/v1/design_day/sheet | head -c 200` shows `fetched_at` and `tabs`. Failures to read Google are reported to Airbrake as `DesignDay::SheetSource::Error` (warning), at most once every 20 seconds.
