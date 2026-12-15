---
name: split-change
description: Split a MakerRepo branch that holds more than one root cause into slices, each commit revertable on its own, with migrations first and stacked branches where one slice needs another. Use when a branch mixes a fix with a refactor, a migration with the code that uses it, or several unrelated changes.
---

# Split a change into slices

The rule (`doc/agents/git-and-prs.md`): one root cause per commit, and each commit could be reverted on its own.

## 1. See the whole change

```sh
base=$(git merge-base HEAD origin/staging)
git log --oneline "$base"..HEAD
git diff --stat "$base"
```

Include uncommitted work (`git status --short`).

## 2. Find the slices

- **Migration first.** A migration that adds a column, table or constraint lands in its own commit, ahead of the code that uses it.
- **Specs travel with their code.** A spec goes in the commit of the code it pins. A pin written before a fix may be its own earlier commit, passing on the old code.
- **Refactor apart from behaviour.** A behaviour-preserving refactor is one slice; the behaviour change that follows is another.
- **Unrelated cleanups** (renames, dead code, typos in other files) are their own slice, or are dropped.
- **Keep one slice** when every file serves one stated goal and none is a prerequisite for another. Do not split a small, single-purpose change.
- Every slice must leave the app working and its specs green.

## 3. Choose stacked or parallel

- **Stacked**: slice B uses something slice A adds (a column, a method). Branch B from A.
- **Parallel**: the slices are related but neither uses the other. Branch each from `staging`.
- Keep stacks shallow (two or three deep). Do not fold independent slices into one to keep a stack short.

## 4. Propose before acting

Show the plan and wait for a yes:

```
Slice 1: <behaviour, in plain words>, branch from staging
  files: ...
Slice 2: <behaviour>, stacked on slice 1
  files: ...
Why: <two sentences>
```

## 5. Build the slices

For each slice, starting nearest `staging`:

```sh
git switch -c <slice-branch> <base-branch>
git checkout <original-branch> -- <files of this slice>
git add -p                    # when one file holds two slices
git commit                    # message describes behaviour; never --no-verify
```

Run the `verify-change` skill on each slice.

When a lower slice changes after review, move the slices above it onto its new tip:

```sh
git rebase --onto <slice-1-new-tip> <slice-1-old-tip> <slice-2-branch>
```

Do not push or open pull requests unless a person asked you to.
