---
name: new-task
description: Start a new task in this project. Confirms the goal/scope, reads the required onboarding docs, runs a registry relevance check to load only applicable knowledge-registry entries, opens a dated episode file capturing the task's goal, plan, and how it will be proven, then creates a task branch when the project is a git repo. Use at the start of any new task or work session in this project.
---

# new-task

## 1. Brief interview
Ask just enough to state the task's goal/scope in a sentence or two — not the full interview
(that's step 4). If the request already says it, don't ask. This drives the registry relevance check in step 2.

## 2. Onboard (curated layer + relevant registry entries)
Read, in order: `AGENTS.md`, `docs/CODE_STANDARDS.md`, `README.md`, `docs/INDEX.md`; skim
`docs/BACKLOG.md`. Do NOT read every episode — durable knowledge has been promoted into the
registries. Pull a specific episode from `docs/episodes/` only if it is clearly relevant to this
task.

Then run the registry relevance check instead of reading all four registries in full:
- Run `uv run --project docs/tools python docs/tools/registry_index.py --index`.
- Dispatch a subagent (or perform the check yourself if no subagent mechanism is available) with
  the task's brief goal/scope (from step 1) and the index output, asking it to name only the
  entry ids relevant to this task.
- If it returns any entry ids, run
  `uv run --project docs/tools python docs/tools/registry_index.py --fetch <id> [<id> ...]` and read
  the result — for any entry whose output shows a `draft_ref` path (instead of inline content), open
  that `docs/memory/promotion-drafts/<slug>.md` file directly. Only these matched entries' full
  content loads into context.
- A relevance pass returning zero matches is normal (new project, novel task) — proceed with no
  loaded registry content, no special-casing.

## 3. Recap
Give the user a short "here's what I understand about this project and your task" recap to confirm
onboarding worked — mention any matched registry entries from step 2. Keep going; don't wait for a
reply.

## 4. Choose the mode and plan
Try to write the `## Proof` rows now: what will be true when this is done, and the check that shows
it. Whether you can do that without guessing sets the episode's `mode:`.

**You can → `build`.** Typical of a change to code that already exists.
- Read the code the change touches first. Reproduce a bug before planning its fix.
- Add a row for each behavior that must stay the same.
- Settle small unknowns by reading or running something, not by asking.

**You can't → `explore`.** Typical of a new project or feature, or a goal like "make it better".
- Ask the questions that decide the direction, together in one round.
- Where seeing beats describing, build two or three small, different throwaway versions and show them.
- Agree the direction with the user and record it in `## Plan`. Then write the Proof rows, set
  `mode: build`, and rebuild it properly: prototype code doesn't carry over by default.

A task can be both: build the clear part now and explore the rest as its own task.

Then size the plan:
- **Big task** (several commands or modules, or over about 100 lines of code): produce a written implementation plan, split
  into steps that each end in a check, and link it in the episode's `## Plan`. In a new codebase,
  settle the core data shapes first.
- **Small task:** write the Plan inline in the episode.

## 5. Open the episode
- Determine today's date (`YYYY-MM-DD`) and a short kebab-case `<slug>`.
- Copy `docs/episodes/_TEMPLATE.md` to `docs/episodes/{date}-{slug}.md` (if it exists, append `-2`,
  `-3`, …).
- Fill the frontmatter (`date`, `session`, `status: active`, `mode`, `branch: null`, `signals: []`) and
  the `## Goal / Scope`, `## Plan`, and `## Proof` sections. In `explore`, Proof stays pending until
  the direction is agreed.

## 6. Branch (conditional)
Run `.claude/skills/new-task/scripts/branch-if-git.sh {date}-{slug}` (the same `{date}-{slug}` from
step 5, so the branch name and episode filename always match). It reports one of: `not-a-git-repo`
(this project isn't git-tracked — proceed with no branch, exactly as today), `already-on-task-branch`
(a task branch is already checked out — don't nest a second one), or `created-branch` (the new
branch is now checked out). Untracked files that were already there stay out of the task's commits.
If it also lists `edited-before-task` or `untracked-before-task` files, they would be merged with the
task: ask the user what to do with any that don't belong to it. Never run `git init` yourself to force this step to apply — an ungated
project simply skips it. If (and only if) it reports `created-branch`, set the episode's `branch:`
frontmatter field to `{date}-{slug}` — this is what lets `closeout` later verify it's merging the
right branch. Exception: if it reports `already-on-task-branch` in a git worktree made for this task
(common for subagents), set `branch:` to that current branch name so `closeout` can merge it.

## 7. Work
Make the smallest change that meets the goal. Run each Proof check on the real thing without the
change and again with it, and record what you saw. A check for new behavior that already passes without the change proves
nothing, so find a better one. If the work shows the goal was wrong or unclear, set `mode: explore` and go back to step 4.

As you work, keep these episode sections current: `## Log` (key decisions), `## Files touched`
(every file you create/edit), `## Promotion candidates` (terms/rules worth promoting), and
`signals:` (one entry per reusable pattern, per the schema comment in `_TEMPLATE.md` — most tasks
add none). When the work is done, run `closeout` without waiting to be asked.
