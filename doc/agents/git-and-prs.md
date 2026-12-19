# Git, commits and pull requests

Read this before you branch, commit or describe a pull request. The "Commits and pull requests" section of `AGENTS.md` still applies.

## Branches

- Work on a branch in its own git worktree, inside the devcontainer.
- Hotfixes branch off `staging`. Pull requests target `staging`. Maintainers merge `staging` into `master`.
- Agents never push to `staging` or `master`, never force-push, never merge a pull request, and never comment on pull requests or issues unless a person asked for that comment.
- Push a branch only when a person asked you to.
- `.claude/settings.json` denies the usual forms of these pushes, force pushes, remote branch deletes, `gh pr merge` and commands run with `RAILS_ENV=production`. Those rules match command text only; they are a guard, not a boundary. A plain `git push` while `staging` or `master` is checked out names no branch, so no rule can catch it: never push from those branches.

## Commits

- One root cause per commit. Ask: could this commit be reverted on its own, leaving a working app? If not, it holds two things or depends on a later commit.
- Specs travel in the same commit as the code they pin; a pin written before a fix may be its own earlier commit.
- A migration goes in its own commit, ahead of the code that uses it.
- The message describes behaviour in plain English: what the app does now that it did not do before, or what it stops doing. Not the files touched, not the process.
- Never `--no-verify`. If a hook fails, fix what it found.
- No tracker or defect IDs, no AI attribution or co-author trailers, no personal data, no secrets. The repository is public.
- Do not describe a security problem in a way that helps an attacker before the fix ships: say what the code does now, not how the old code could be abused.

## Splitting a change

Use the `split-change` skill (`.claude/skills/split-change/SKILL.md`) when a branch holds more than one root cause.

## Pull request descriptions

- Say what changes for users, and why.
- Say how the change was checked: which specs and checks ran, with their results. Never describe a check you did not run.
- List any deploy step, backfill or manual check, and add it to `doc/maintenance.md`.
- Name any change to `/api/v1` or to an endpoint another app uses, and how that app was checked (`doc/agents/other-apps.md`).
- No AI attribution, no tracker IDs, no personal data.
