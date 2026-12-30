# AGENTS.md

Instructions for anyone, human or AI agent, changing this repository. MakerRepo is production software used every day by the uOttawa Makerspace: treat every change as one that will touch real users and real data.

## Read before you…

The rules in this file are the hard ones. These pages add how to follow them; they never relax them.

- change a migration, a rake task, a backfill or anything that deletes or rewrites stored data: `doc/agents/data-safety.md`;
- write, change or debug a spec: `doc/agents/specs.md`;
- review a change: `doc/agents/reviews.md`;
- branch, commit or write a pull request description: `doc/agents/git-and-prs.md`;
- change a route, a JSON response, a serializer or anything under `/api/v1`: `doc/agents/other-apps.md`;
- write markup that repeats on other pages, or change a view component: `doc/agents/ui-components.md`.

A folder with its own `AGENTS.md` adds rules for that folder. Every `AGENTS.md` has a `CLAUDE.md` beside it that holds only `@AGENTS.md`: write instructions in `AGENTS.md`. Personal instructions go in `AGENTS.local.md` at the root, which is git-ignored.

Shared reviewer agents live in `.claude/agents/` (code, security and style, always run as separate agents) and shared skills in `.claude/skills/` (`verify-change`, `split-change`, `fix-flaky-spec`). Before handing work back, run the `verify-change` skill.

## Stack

- Rails 8.1, Ruby 4.0, PostgreSQL 17, Solid Queue (jobs and recurring tasks in `config/recurring.yml`), Solid Cache, Solid Cable.
- Front end: Vite (`vite_ruby`), Stimulus and Turbo. Scripts are moving from JavaScript to TypeScript: write a new one in `.ts` (see "TypeScript" in `doc/maintenance.md`); the tests under `spec/javascript` stay JavaScript. New colours go through the `--mr-color-*` purpose tokens (`app/javascript/stylesheets/tokens/`), never hex literals in a stylesheet.
- Tests: RSpec (request, model, job, system specs with Capybara/Selenium), Vitest for JavaScript unit tests.
- Deployed with Docker Compose (`docker-compose.production.yml`): a `web` container and a `worker` container that runs Solid Queue.

## Working environment

- Develop in the devcontainer (`.devcontainer/`); run Ruby, RSpec, Rails and Yarn commands inside it, not on the host.
- Work on one branch per change, each in its own git worktree.
- Never run commands against the production database. Never point a local tool at production credentials.

## Data safety comes first

- No change may delete or overwrite stored data unless that data is provably redundant and the maintainers approved that specific case.
- Data migrations copy, never move: keep the old column or table, record what changed, and make `down` restore it exactly.
- Rehearse every migration and every data-changing task on a scratch database restored from a recent backup. Compare row counts before and after, and check that `down` restores the data.
- Prefer blocking an action with a clear message (or hiding a row) over destroying it.
- Hard invariants belong in the database: foreign keys, `NOT NULL`, unique indexes, check constraints. A new unique index first checks for existing duplicates and stops with a message instead of removing rows.
- Work that can run twice (jobs, webhooks, rake tasks, form submits) must be safe to run twice: claim the work atomically, use unique keys, and pass a stable idempotency key to external services.

## Hands-off code

- Card readers (tap boxes): what readers send to `/rfid/card_number` and what they get back, in `app/controllers/rfid_controller.rb`, `app/services/rfid_tap.rb` and `app/models/pi_reader.rb` (see `doc/tapbox.md`). The reader software belongs to another team. Do not change the request, the response or the reader data this app keeps without the maintainers' approval.

## How to change code

- **Read the source, do not guess.** For a gem's API, read the installed version (`bundle info --path <gem>`), not memory or another version's docs.
- **Check sibling files first.** Before adding code, read the files beside it and follow their patterns.
- **Fix the root cause.** No band-aid fixes: no rescue that swallows an error, no retry around a race, no special case for one record, no widened timeout to make a test pass. If the root cause is out of reach, document it instead of hiding it.
- **Pin behaviour before changing it.** Before a fix or refactor, write specs (unit, request or end-to-end, whichever proves it) that pass on the current code. Then change the code against them. A fix comes with the spec that fails without it.
- **Leave the code simpler.** Prefer plain Rails: rich models with clear public methods, small plain Ruby objects under `app/models/` when a model method is not enough. Do not add service, form or presenter layers by default.
- **Model callbacks: internal yes, external no.** A callback may normalise the record, refuse a delete, write app-internal records (activity or audit rows), touch, keep a counter, broadcast, or enqueue an idempotent internal job after commit; such a job is also added to the allowlist in `spec/config/model_callback_side_effects_spec.rb`, with why it is internal and idempotent. Mail to people, Shopify, Google, payments and any other HTTP call are never done from a callback, because callbacks also run in backfills, rehearsals and the console: the controller, job, webhook or rake task that owns the operation calls them after its transaction commits. A new callback is one line naming a method. `spec/config/model_callbacks_spec.rb` lists every callback with its category. `spec/config/model_callback_side_effects_spec.rb` builds a record of every model (from its factory, or in the spec), creates, updates, touches and destroys it, except the models that spec lists as created-only, skipped or refusing deletion, each with its reason, and fails if a step delivers or enqueues mail, enqueues a job outside its allowlist, or attempts an HTTP request; a callback whose condition those steps do not meet says so in `spec/config/model_callbacks.yml`.
- **Complexity may not go up.** No method may newly exceed a cyclomatic complexity of 7, and a method already above it may not grow (RuboCop `Metrics/CyclomaticComplexity`, checked by `bin/ruby-lint`; ESLint `complexity`). Extract well-named private methods instead.
- **Coverage may not go down**, for lines or branches, in Ruby or JavaScript. New branches need specs that take them. Ruby coverage is SimpleCov (CI's `coverage` job fails below the floor in `bin/coverage_collate`); JavaScript coverage is the Vitest unit tests only (see "JavaScript coverage" in `doc/maintenance.md`).
- **Authorization lives on the model.** A rule is a positive predicate on the model (for example `rental.editable_by?(user)`), and the controller checks it, through a concern named for the capability when several controllers share it. No Pundit and no policy classes.
- Style follows the 37signals conventions (rich models, concerns named for a capability, REST resources for state changes, positive naming), except where this file says otherwise.
- Repeated UI is built as ViewComponents (`app/components/`), each with its Stimulus controller and scoped CSS beside it; one-off markup stays a partial. New JavaScript is Stimulus controllers that touch only their own element: nothing on `window`, no document-wide queries.
- Do not change the request or response contract of `/api/v1` (documented in `doc/api/v1/`) or the endpoints used by the staff app and Design Day without coordinating with those front ends. Read `doc/agents/other-apps.md` first.

## Tests

- Run the whole suite in parallel: `RAILS_ENV=test bundle exec rake parallel:setup` once (or `SETUP=1 bin/parallel_rspec`), then `bin/parallel_rspec`. `parallel_tests` is a test-group gem, so its rake tasks only exist in the test environment. CI runs `CI=1 COVERAGE=1 bin/parallel_rspec` split into four shards (`SPEC_SHARD=1/4` to `4/4`) and merges their coverage; see `doc/maintenance.md`.
- Run targeted specs with `bundle exec rspec <paths>`, or in parallel with `bin/parallel_rspec <paths>`.
- JavaScript: `yarn test:js`, `yarn test:js:coverage` (unit tests with coverage thresholds; report in `coverage/js`), `yarn lint:js`, `yarn typecheck:js`, `yarn dup:js` (fails on a copied block). Formatting: `yarn prettier:check`. CSS: `yarn lint:css`. ERB: `bin/erb-lint`. Ruby: `bin/ruby-lint` (RuboCop; CI fails on offences that are not in `config/ruby-lint-baseline.txt`).
- Schema checks CI also runs: `bin/schema-drift` on pull requests that change `db/`, and `spec/config/schema_rules_spec.rb` in the suite; see "Schema checks" in `doc/maintenance.md`.
- Security checks CI also runs: `bundle exec brakeman -w1`, `bundle exec bundle-audit check --update`, `bundle exec ruby-audit check`.
- Assert outcomes, not mechanisms: persisted state, rendered content, HTTP status and redirects, and mail by what was delivered (`perform_enqueued_jobs` with `ActionMailer::Base.deliveries`).
- System specs use Capybara's waiting matchers; never `sleep`. Stub external services (Shopify, Google, GitHub) at the boundary.
- Tests must be deterministic: freeze time where dates matter, and never depend on wall-clock speed.

## Documentation

- The maintainers keep private flow notes, one page per user-facing and background flow, in `doc/flows/`. That folder is git-ignored and never committed. When it exists in your checkout, any change to behaviour, a route, a job, a schedule, a mail or a data path updates the matching page in the same change, and a new flow gets a new page linked from its README. Never commit these pages or quote them in commits, code comments or pull requests.
- `doc/maintenance.md` covers operations (scheduled tasks, backfills, deploy steps). Update it when you change how something is run in production.
- Write docs from the code as it is, in plain neutral English. No personal data in docs, specs or fixtures.

## Commits and pull requests

- One root cause per commit. Commit messages describe behaviour in plain English.
- This repository is public: no internal tracker IDs, no security-sensitive wording that would help an attacker before a fix ships, no secrets, no personal data.
- No AI attribution or co-author trailers in commits or pull request descriptions.
- Hotfixes branch off `staging`. Pull requests target `staging`; maintainers merge.
- Do not add a dependency without the maintainers' approval. Pin exact versions for JavaScript dev tools.
