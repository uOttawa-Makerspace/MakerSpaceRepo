---
name: verify-change
description: Run the checks that match a MakerRepo change (targeted specs, RuboCop, ERB lint, Vitest, ESLint, typecheck, Brakeman) before handing the work back, and report exactly what ran and what passed. Use when a change is ready for review or before saying work is done.
---

# Verify a change

Run these inside the devcontainer, in the worktree of the change. Run only what the change touches; the full suite is `bin/parallel_rspec` (see `doc/agents/specs.md`).

## 1. List what changed

```sh
base=$(git merge-base HEAD origin/staging)
git diff --name-only --diff-filter=d "$base" HEAD
git status --short
```

Include uncommitted files. Group them: Ruby (`*.rb`, `*.rake`), templates (`app/views/**/*.erb`, `app/components/**/*.erb`), JavaScript (`app/javascript/**`, `app/components/**/*.js`, `spec/javascript/**`), migrations, other.

## 2. Specs for the changed files

- For each changed Ruby file, find its specs: the spec at the matching path (`app/models/locker_option.rb` to `spec/models/locker_option_spec.rb`), and the specs that name its class, route or message (`grep -rln`).
- Run them with `CI=1 bundle exec rspec <paths>`. Use `bin/parallel_rspec <paths>` when there are many.
- A migration: run its spec in `spec/migrations/`.
- A model changed (`app/models/`): also run `CI=1 bundle exec rspec spec/config`. It holds the callback specs (`spec/config/model_callbacks_spec.rb`, `spec/config/model_callback_side_effects_spec.rb`); a new or changed callback is listed with its category in `spec/config/model_callbacks.yml`.
- An `AGENTS.md`, a file in `.claude/` or a page in `doc/agents/` changed: run `CI=1 bundle exec rspec spec/config/agent_instructions_spec.rb`.
- Do not run browser (system) specs unless the change is in a page's behaviour and you were asked to.

## 3. Linters

- Ruby: `bin/ruby-lint` (RuboCop on the whole repository against the committed baseline, as CI runs it). It fails on any new offence, on a method newly over a complexity of 7, and on one already over it that grew. `bundle exec rubocop <file>` shows a file's offences.
- Templates changed: `bin/erb-lint` (it lints all of `app/views` against the committed baseline).
- JavaScript changed: `yarn vitest run <matching spec/javascript files>`, then `yarn lint:js`, `yarn typecheck:js` and `yarn dup:js`. For coverage thresholds as CI runs them: `yarn test:js:coverage`.

## 4. Security

`bundle exec brakeman -w1` (the level CI runs). When `Gemfile.lock` changed, also `bundle exec bundle-audit check --update` and `bundle exec ruby-audit check`.

## 5. Report

Report each check that ran, with its command and its real result, copied from the output:

```
rspec spec/models/locker_option_spec.rb spec/requests/locker_checkout_link_request_spec.rb: 48 examples, 0 failures
bin/ruby-lint: no new offenses
bin/erb-lint: no new offenses
brakeman -w1: 0 warnings
not run: system specs (not asked), yarn test:js (no JavaScript changed)
```

- Never describe a check you did not run, and never round a failure into a pass.
- A check that ran zero examples or zero files tested nothing: say so.
- A failure you think is unrelated is still reported, with the spec name and the first error line. Do not retry it until it passes; see the `fix-flaky-spec` skill.
