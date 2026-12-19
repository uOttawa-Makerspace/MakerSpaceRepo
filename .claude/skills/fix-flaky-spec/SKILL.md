---
name: fix-flaky-spec
description: Find and fix the root cause of a MakerRepo spec that passes and fails intermittently, without retries, sleeps, longer timeouts or weaker assertions. Use when a spec fails in CI or locally and passes on a rerun, or fails only in some seeds or shards.
---

# Fix a flaky spec

A flake is a bug: in the spec (it reads before the page or the data is ready, depends on order, time or random data) or in the app (a race between requests, jobs or threads). See "Flakes are bugs" in `doc/agents/specs.md`.

## 1. Reproduce

- Note the exact failure: spec file and line, error, seed (`Randomized with seed <n>`) and the CI shard if any.
- Run it with that seed: `bundle exec rspec <file> --seed <n>`. Then the whole file, then the files that ran before it in the same process (`--bisect` finds an order dependency: `bundle exec rspec <files> --seed <n> --bisect`).
- If it will not fail, run it repeatedly and count: `for i in $(seq 20); do bundle exec rspec <file:line> >/dev/null 2>&1 || echo fail; done | wc -l`.

## 2. Measure before you change anything

- Record the failure rate over a fixed number of runs, and the run time as the median of three runs.
- Keep the numbers: the fix is proven by the same measurement afterwards.

## 3. Find the root cause

Common causes here:

- `.first`, `.last` or `.take` without `.order`; `eq` on an unordered list (use `match_array`).
- A hard-coded id, or data from another spec that was not cleaned up.
- Faker producing a value the code handles differently (an apostrophe, an accent, a long string).
- Time: no `travel_to`, a date near a clock change or the end of a semester, a time zone difference between Ruby and the browser.
- System specs: reading or clicking before the page updated. Wait for what the user would see with a Capybara waiting matcher (`have_content`, `have_css`, `have_current_path`) first.
- An outside service reached for real instead of stubbed at the boundary.
- In the app: two requests or jobs racing on the same row without an atomic claim or a lock.

Read the code under test, not only the spec. If the app races, the fix is in the app, with a spec that proves it.

## 4. Fix

- Never add a retry, a `sleep`, a longer wait or timeout, or a weaker or deleted assertion.
- Change one thing at a time. If an approach did not help, revert it before you try the next.
- Keep every assertion the spec had.

## 5. Prove it

- Rerun the failing seed, then the same repeated runs as in step 2: zero failures, and the median time not worse without a reason.
- Run the other specs that share any helper, factory or shared context you changed.
- Report the before and after numbers, the root cause in one sentence, and what changed.
