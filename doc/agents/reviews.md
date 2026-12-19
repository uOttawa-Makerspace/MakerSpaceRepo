# Reviewing a change

Read this before you review a change here, whether you are a person or one of the reviewer agents in `.claude/agents/`. Code, security and style are reviewed separately: never combine the code review and the security review in one pass or one agent.

The reviewer agents can read and search files only: they cannot run git, specs or any other command. Whoever starts one gives it the commit messages and the diff, and runs any spec that would settle a finding.

## Read first

- The commit messages and the pull request description: what the change claims to do.
- The whole diff against its base branch, then the surrounding code of every changed method and every caller of it (search for them).
- `AGENTS.md` and any `AGENTS.md` in the folders of the changed files. A finding may cite one of their rules; quote it.

## Order

Work through these in order and stop going deeper on a layer once you have found its blocking issue.

1. **Scope.** Does the change do what it says, and only that? One root cause per commit. Unrelated edits, renames or refactors mixed in are a finding. Hands-off code (listed in `AGENTS.md`) changed without the maintainers' approval is blocking.
2. **Data safety.** Anything that deletes, overwrites or stops recording stored data. Migrations: copy not move, `down` restores the data, a check for existing rows before a new constraint, a comment on how `down` was rehearsed (`doc/agents/data-safety.md`). Work that can run twice: is it claimed atomically?
3. **Authorization.** For every new or changed action: who is admitted and who is refused, read from the controller and the model predicate it checks. Ownership checked on every record id taken from params.
4. **Behaviour pins.** Specs for the allowed roles and the refused ones (`doc/agents/specs.md`), a spec that fails without the fix, and existing specs that touch the changed code still holding. A changed seed, factory or fixture that makes an old pin pass is a behaviour change.
5. **Complexity and coverage.** No method newly over a cyclomatic complexity of 7, none already above it grown; no new branch without a spec.
6. **Style.** Plain Rails, rich models, names, the 37signals conventions with this repository's overrides. Style findings never block.

Also check: mail, jobs or HTTP called inside a transaction or from a model callback; contract changes to `/api/v1` or endpoints other apps use (`doc/agents/other-apps.md`); outside services reached from specs without a stub.

## Findings

- **Precision first.** An inaccurate finding is worse than a missed one. Before you report it, re-read the code and confirm the issue is real; run a targeted spec if that settles it (a reviewer agent names the spec and its caller runs it).
- **One finding per root cause.** Five symptoms of one mistake are one finding that lists the five places.
- **Blocking** only when the change cannot merge without the fix: a bug, data loss, an authorization gap, a broken rule from `AGENTS.md`, a missing pin for a changed behaviour. Everything else is non-blocking; say so.
- Each finding gives:
  - `file:line`;
  - a concrete failure scenario: the input, the user or the sequence of events, and what goes wrong;
  - the impact: who is affected and how badly;
  - a suggested fix, as code when it is short.
- Do not report: issues that were there before the change, what a linter already catches, guesses that depend on input you cannot name, or general advice.
- If nothing survives, say "No findings" and list what you checked, one line each with the `file:line` you read.

## Verdict

- Any blocking finding: changes requested.
- Only non-blocking findings, or none: ready, with the non-blocking ones listed.
