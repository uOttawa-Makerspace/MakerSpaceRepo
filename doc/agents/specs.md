# Specs

Read this before you write or change a spec, or when a spec fails. The "Tests" section of `AGENTS.md` still applies.

## Pin first

- Before a fix or refactor, write specs that pass on the current code and pin the behaviour you are about to touch. Then change the code against them.
- A fix comes with a spec that fails without it. Check that it does: revert the fix, run the spec, see it fail, put the fix back.
- A pin that starts failing means behaviour changed. Do not edit seeds, factories or shared fixtures to make it pass again; either the change is wrong or the pin needs a deliberate, explained update.

## Migrations

Run a migration with `.migrate(:up)` and `.migrate(:down)`, not `.new.up`, `.new.down` or `public_send`: only `migrate` tells `strong_migrations` which way it goes, so otherwise it checks a newer migration's `down`, which a real rollback does not.

## Roles: one spec per role that matters

For every action you add, or whose gate, model predicate, params or response you change, cover:

1. a guest (not signed in);
2. a signed-in user without the permission;
3. each role that is allowed (for example volunteer, staff, admin, or staff of another space where spaces matter);
4. the owner of the record, and another user acting on the owner's record;
5. invalid input (missing or malformed params, a record that does not exist);
6. the happy path, asserting the persisted state and the mail that was delivered.

A new route also gets its row in `spec/fixtures/role_matrix.yml`; `spec/controllers/role_matrix_spec.rb` checks every route against it, and rewrites it when run with `ROLE_MATRIX_WRITE=1`. Review every change to that file.

## Assert outcomes

- Assert what the user or the database sees: persisted rows, rendered content, HTTP status, redirects, flash messages.
- Assert mail by what was delivered: run the jobs with `perform_enqueued_jobs` and read `ActionMailer::Base.deliveries`.
- Do not assert that a method was called when you can assert what it did.

## Determinism

- Never call `.first`, `.last` or `.take` on a relation without an explicit `.order(...)`: PostgreSQL returns rows in no fixed order.
- Use `match_array` (or `contain_exactly`) when the order of results does not matter.
- Never hard-code a database id. Use the record you created.
- Do not depend on what Faker generates: when the format matters (an email, a name with an accent, a length), write the value.
- Freeze time with `travel_to` wherever dates, times, semesters or time zones matter. Pick a date that is not near a clock change unless that is the point of the spec.
- System specs use Capybara's waiting matchers (`have_content`, `have_css`, `have_current_path`). Wait for what the user would see before reading it or clicking again. Never `sleep`.
- Do not depend on wall-clock speed or on the order other spec files run in.

## Flakes are bugs

- An intermittent failure is a bug in the spec or in the app (a read before the page updated, a race between two requests), never "load". Find the root cause.
- Never add a retry, a `sleep`, a longer timeout or a weaker assertion to make it pass.
- Use the `fix-flaky-spec` skill (`.claude/skills/fix-flaky-spec/SKILL.md`).

## Outside services

- The test environment has its own made-up credentials (`config/test_credentials.rb`) and needs no key, so the suite also runs for Dependabot and forks. When code reads a new credential that a spec needs, add a made-up value there; a section left out reads as not configured.
- Stub outside services (Shopify, Google, GitHub, any HTTP) at the boundary. WebMock blocks real connections in specs (`spec/support/webmock.rb`); add a stub for the exact request, or use the helpers in `spec/support/` that already exist for Shopify.
- Development credentials can reach live services. Never run a spec, script or console session that would call them for real.

## Forms on every page

`spec/requests/page_forms_spec.rb` sends every form of every page the page crawl reaches, as guest, regular user, the owner of the seeded records, staff and admin, with the empty fields filled in and the check boxes without a hidden field ticked. It fails when a page sends a field the server does not use, puts a form inside a form, or when a page or a submit answers 500. The message names the page, the role, the form and the field.

- An unused field is usually a misspelt or wrongly nested name, or one the permit call leaves out. Fix the form or the action. If the field is ignored on purpose, add it to `ON_PURPOSE` (`spec/support/form_crawl_expectations.rb`) with the reason, and say so in the commit message: a new entry is an edited check (`doc/agents/reviews.md`).
- A field counts as used when a permit call keeps it, code outside the views reads it, or the controller names it (and no permit call dropped it). The last rule lets through a field the action names but never reads for that form, so the spec does not replace the form's own request spec.
- A form that needs a record no role has yet is not sent: add the record in `spec/support/form_crawl_world.rb`.

## Running specs

- While working: `bundle exec rspec <paths>` for the specs of the files you changed.
- Before handing work back: the `verify-change` skill.
- The whole suite in parallel: `RAILS_ENV=test bundle exec rake parallel:setup` once, then `bin/parallel_rspec`. CI runs `CI=1 COVERAGE=1 bin/parallel_rspec` in four shards (`SPEC_SHARD=1/4` to `4/4`); see `doc/maintenance.md`.
- JavaScript: `yarn test:js`; with coverage thresholds as CI runs it: `yarn test:js:coverage`.
- Coverage may not go down. A new branch needs a spec that takes it.
- No personal data in specs or fixtures.
