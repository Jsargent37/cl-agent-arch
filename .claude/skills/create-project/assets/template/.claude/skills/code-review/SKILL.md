---
name: code-review
description: Structured review of the current task's changes against the project's CODE_STANDARDS and knowledge registries, with an explicit PASS/FAIL gate per category. Fixes what it safely can and reports the rest. Use before testing, closeout, or any time a review is requested.
---

# code-review

## 1. Resolve the change set
- If a git repo exists: run `.claude/skills/code-review/scripts/review-diff.sh` (add `--stat` for an
  overview). It shows everything the task changed, committed or not; plain `git diff` misses
  committed work.
- Else: use the active episode's `## Files touched`.
- Else: ask the user which files to review.

## 2. Review
Check the changed code against `docs/CODE_STANDARDS.md` (DRY/SOLID/KISS/OOP, ≤50 LoC functions,
naming, comments ≤2 lines, public-only docstrings, dead code, logging/error handling, tests, doc
currency) plus `docs/memory/PROCEDURES.md`, `docs/memory/GUARDRAILS.md`, `docs/memory/LESSONS.md`,
and `docs/memory/SEMANTICS.md`. Keep it scoped to the diff, not the whole codebase. Also confirm
the implementation matches the task's stated goal/plan, and that no unrelated changes are included.

**Comment pass.** If the diff adds or changes an inline comment or a suppression, dispatch a subagent
to judge them, whatever the size of the task. Give it only the diff command and the Comments section
of `docs/CODE_STANDARDS.md`. For each one it returns keep, delete, fix the code, or enforce, with
`file:line`. Check a "delete" against the surrounding code before acting on it. Judge them yourself
only if you have no way to dispatch a subagent.

## 3. Report

```
## Code Review Report

### Goal Alignment
Status: PASS | FAIL
- [action item if FAIL]

### Tests
Status: PASS | FAIL
- [action item if FAIL]

### DRY / SOLID / KISS / OOP
Status: PASS | FAIL
- [action item if FAIL, cite the specific principle]

### Comments
Status: PASS | FAIL
Judged by: subagent | author (no subagents available) | n/a (no inline comments or suppressions)
- [action item if FAIL, cite the comment]

### Registries (Procedures/Guardrails/Lessons/Semantics)
Status: PASS | FAIL
- [action item if FAIL]

### Overall
Status: PASS | FAIL
```

An overall FAIL blocks progression to testing or closeout — fix the identified issues and re-run
`code-review` before continuing.

## 4. Fix
Fix what you found, then review the result again. A finding that would change the task's agreed goal
or design goes to the user; a worthwhile improvement outside the task goes to `docs/BACKLOG.md`.

## 5. Record
Append a one-line summary to the active episode's `## Log` (e.g. "code-review: PASS; 2 safe fixes
applied" or "code-review: FAIL — goal alignment, tests").

## 6. Commit (conditional)
On an Overall PASS (after step 4's fixes, if any, are applied): run
`.claude/skills/code-review/scripts/code-review-commit.sh "<descriptive message>"`. It reports
`not-a-git-repo` for a
non-git project (nothing to do), or commits and records the branch as reviewed at that commit. Run it
even when everything is already committed: `closeout` won't merge code without that record. If a file listed as
`left-out` is needed by the task, `git add` it, then review and run this again. Skip this step entirely on a
FAIL — nothing gets committed until `code-review` actually passes.
