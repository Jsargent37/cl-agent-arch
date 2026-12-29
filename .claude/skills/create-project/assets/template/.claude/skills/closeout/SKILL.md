---
name: closeout
description: Finalize the current task — review it, prove it works, complete the episode, update the registries, sync INDEX/README if structure changed, merge, and report the result. Use at the end of a task or work session.
---

# closeout

## 1. Review and prove
1. **Review.** For a big task with no `## Agent review` record, run `agent-code-review`. Then run
   `code-review` if it has not already passed for this task's changes; do not proceed past a FAIL.
2. **Prove.** Fill every row of the episode's `## Proof` table from a run against the reviewed code.
   - **Over 100 changed lines of code** (tests, data, and docs don't count): a subagent that wrote
     none of it runs the checks, however clear the request was. Hand it the goal, the `Done when`
     and `Check` columns, and how to run the project — not your results. It reports what it saw; you
     record that and set `Checked by: subagent`.
   - **Smaller:** run them yourself and leave `Checked by: author`.
   - **No way to dispatch a subagent:** run them yourself and set
     `Checked by: author (no subagents available)`.
   - A row that fails means a fix, a new `code-review`, and a fresh run of the affected rows.
3. Run `.claude/skills/closeout/scripts/check-episode.sh docs/episodes/<episode>.md` and settle
   whatever it reports. Record results as you saw them: a check you couldn't run is
   `inconclusive: <why>`, never `pass`.

## 2. Stop only if you need the user
Go straight to step 3 unless one of these holds. Then ask about that one thing and wait:
- The episode is still `mode: explore`.
- A Proof row is inconclusive. If the user accepts the gap, record `accepted: <what they accepted>`.
- Finishing needs a step listed in `AGENTS.md` → "When to ask".

## 3. Finalize the episode
Fill `## What was completed`, `## What worked well`, `## What didn't work well`, `## Learnings`.
Populate `related:` links + tags. Set `status: closed`. After closeout the episode is
append-only history.

## 4. Promotion pass (finalize → draft → record)
1. **Finalize the episode first** (step 3 above must be done). Before hunting for small
   extractable bullets, ask: is the whole episode itself one multi-step procedure? If so, that is
   the single candidate — its content belongs in one `docs/memory/promotion-drafts/<slug>.md`
   file, not several atomized entries.
2. **Draft the update.** For each candidate (guardrail, procedure, lesson, or term), either:
   - match an existing entry by id/summary similarity: append this episode to its `episodes` list,
     increment `promotion_count`, and extend `content`/`draft_ref`; or
   - add a new `status: draft` entry with best-guess `applicability` tags (existing
     `SEMANTICS.md` ids preferred; a genuinely new tag is marked provisional, not silently added).
   Long procedure content goes in a new/extended `docs/memory/promotion-drafts/<slug>.md` file via
   `draft_ref`, never inlined at length in `content`.
3. **Record it.** Write the registry changes and any new/updated `promotion-drafts/` files; each
   new/updated entry links back to its source episode; mark the episode's candidates resolved.
   Entries stay `status: draft`, and `distill` confirms with the user before one becomes a rule. If a
   candidate contradicts an existing entry, leave the entry alone and raise it in step 9.
4. Do NOT edit `CODE_STANDARDS.md` — it is universal and reserved for the projects-level skill.

## 5. Sync structure
If files/folders changed materially, update `docs/INDEX.md` and `README.md`. Confirm
any deferred items are recorded in `docs/BACKLOG.md`.

## 6. Doc hygiene
Fix any obviously broken markdown links or `[[wikilinks]]` in files this task touched (see
`docs/ONBOARDING.md`'s markdown-conventions section). A rule specific to one dependency/subsystem
belongs in a scoped note next to that subsystem, never in `PROCEDURES.md`/`GUARDRAILS.md`.

## 7. Tidy
Remove scratch/temp files (deletion prompts per settings). If Python, verify `pyproject.toml`/
`.venv` are consistent. Sweep leftover `TODO:` markers and resolve or note them.
If this step changes code, run `code-review` again: step 8 refuses code the review didn't see.

## 8. Branch cleanup (conditional)
Read the active episode's `branch:` frontmatter field, then run
`.claude/skills/closeout/scripts/merge-if-git.sh "<that value>"` (pass it empty/omit it if the field
is `null`; add `--no-delete` if the user wants the task branch kept after merging instead of
deleted). It reports one of: `not-a-git-repo` or `already-on-default-branch` (both normal no-ops —
nothing else to do), `no-recorded-branch-skip-merge` (the episode has no `branch:` value — nothing
to merge), `still-exploring-skip-merge` or `proof-incomplete-skip-merge` (go back to step 1),
`unreviewed-changes-skip-merge` (the files it lists changed after the last passing review, or are
documents closeout doesn't create — never delete or commit one you didn't make, ask the user about
it; run `code-review` on the rest, then rerun the Proof checks it affects), `current-branch-mismatch-skip-merge` (the checked-out
branch isn't the one the episode recorded — refuses rather than merging/deleting the wrong branch),
`detached-head-skip-merge` (HEAD is detached — refuses rather than attempting a nonsensical merge),
`default-worktree-busy-skip-merge` (you are in a worktree and the checkout holding the default
branch has unfinished changes — tell the user; never stash or commit them yourself),
`merged-and-deleted` (the recorded task branch is merged into the default branch and removed), or
`merged-and-kept` (merged but the branch was left in place, with `--no-delete`). Before merging it
also warns (to stderr, non-fatal) if the episode file for this branch is not yet `status: closed` or
still has unresolved `TODO:` markers — treat any of these as a sign steps 3/7 were skipped and go
back to them. In a git worktree the merge happens in the checkout that has the default branch, and
the worktree is left detached at the result; remove it only if you created it. If the script exits
with an error because of conflicts, nothing was merged: merge the default branch into the task
branch, resolve, run `code-review`, re-test, and run it again. Untracked files that were there before
the task are left where they are, uncommitted. The merge is local; never push as part of it. Never run
`git init` yourself to force this step to apply.

## 9. Report
Tell the user, in this order: what they have now, the `## Proof` table with who ran the checks,
anything that differs from the plan and why, registry entries added, and what was left for later.
The merge can be reverted, so invite changes instead of asking for approval.
