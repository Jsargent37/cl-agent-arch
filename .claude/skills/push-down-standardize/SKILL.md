---
name: push-down-standardize
description: Update sibling projects after the create-project template changes. Three-way merges each template file, so a project's own edits are kept and overlapping edits are reported instead of overwritten. Use after changing the template, when asked to roll out or push down a template change, or from graduate-to-template.
---

# push-down-standardize

`scripts/push_down.py` does the work. Each tracked project has a `.claude/template-base.json` with
its name and the toolkit commit its template files came from. The script compares that version, the
current template, and the project's files. There is no central project list: any folder next to
`.claude/` that has the file is tracked.

## 1. Preview
Commit the template change first, then run from the projects folder:

```
python3 .claude/skills/push-down-standardize/scripts/push_down.py
```

Add project names to limit it. `~` marks an updated file and `-` a deleted one. "kept" means the
project had deleted a file, so its update was skipped. Show the user the preview if it touches more
than they asked for.

## 2. Apply
```
python3 .claude/skills/push-down-standardize/scripts/push_down.py --apply [NAME ...]
```

- **Git projects** must be clean and on their default branch. The update is one commit on a new
  `<date>-template-sync` branch, with an episode file. Set `"branch_prefix": "codex/"` in the
  project's `template-base.json` if its branches need a prefix.
- **Projects without git** are updated in place. Back up their docs and `.claude/` first.
- A project that can't be updated is reported as SKIPPED, and the others continue.

## 3. Resolve conflicts
A CONFLICT means the project and the template both changed the same lines. The project's file is
left alone. For each one, read both versions, combine them so the project's rule or customization
survives, and ask the user when the two genuinely disagree. Commit the result on the same branch,
then run `push_down.py --mark-synced NAME` and commit that too.

## 4. Check and hand over
In each updated project run:

```
bash .claude/skills/lib/test-git-common.sh
bash .claude/skills/closeout/scripts/test-merge-if-git.sh
bash .claude/skills/closeout/scripts/test-check-episode.sh
bash .claude/skills/code-review/scripts/test-code-review.sh
uv run --project docs/tools python docs/tools/check_registries.py
```

Record the results in the episode's `## Proof` table and run `code-review`; `closeout` won't merge
without both. Report what changed in each project and any conflict you resolved. Fill in and close each episode
and merge the branches only after the user approves.

## Adding an existing project
Projects made by `create-project` are tracked from the start. For one migrated by hand, run
`push_down.py --init <commit> <folder>`, where `<commit>` is the toolkit commit its files came from.

If the project's docs sit outside its code repository, write the code folder's name in
`.claude/code-dir`. The lifecycle scripts then read episodes here and branch, review and merge there.

## Never pushed
`README.md`, `docs/BACKLOG.md`, and `.claude/settings.local.json` belong to the project. Files the
template doesn't have, such as episodes and project skills, are never touched.
