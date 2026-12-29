#!/usr/bin/env bash
# Smoke tests for merge-if-git.sh. Run directly: bash test-merge-if-git.sh
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
merge="$script_dir/merge-if-git.sh"
review="$script_dir/../../code-review/scripts/code-review-commit.sh"
branch_script="$script_dir/../../new-task/scripts/branch-if-git.sh"
failures=0
tmp="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT

expect() {
  local msg="$1"
  shift
  if ! "$@"; then
    echo "FAIL: $msg" >&2
    failures=$((failures + 1))
  fi
}
has() { [[ "$out" == *"$1"* ]]; }
gone() { ! git -C "$main" show-ref --verify --quiet "refs/heads/$1"; }
on_main() { git -C "$main" cat-file -e "main:$1" 2>/dev/null; }
clean() { [[ -z "$(git -C "$main" status --porcelain)" ]]; }

# write_episode <file> <branch> [<proof result>]
write_episode() {
  printf 'status: closed\nbranch: %s\n\n## Proof\n\n| Done when | Check | Before | After | Result |\n|---|---|---|---|---|\n| it works | `a | b` | no | yes | %s |\n\n## Learnings\n' \
    "$2" "${3-pass}" >"$1"
}
record_review() { (cd "$1" && bash "$review" "feat: reviewed work" >/dev/null); }

# fixture <name>: a repo on main, plus a linked worktree on branch "task" with reviewed, proven work.
fixture() {
  main="$tmp/$1" wt="$tmp/$1-wt"
  mkdir -p "$main/docs/episodes"
  (
    cd "$main" && git init -q -b main && git config user.email t@t.com && git config user.name t
    echo base >f.txt && echo "x" >docs/episodes/base.md && git add -A && git commit -qm init
    git worktree add -q -b task "$wt" && cd "$wt"
    write_episode docs/episodes/2026-01-01-other-name.md task
    echo new >new.txt && git add -A && git commit -qm work
  )
  record_review "$wt"
}
run() { out="$(cd "$1" && bash "$merge" "${@:2}" 2>&1)"; code=$?; }

fixture ordinary
run "$wt" task
expect "worktree merge reports success: $out" has "merged-and-deleted: task -> main"
expect "work reaches main" on_main new.txt
expect "main checkout stays clean" clean
expect "task branch is deleted" gone task
expect "episode is found by its branch field" eval '! has "episode file not found"'

fixture keep
run "$wt" --no-delete task
expect "--no-delete keeps the branch" eval 'has "merged-and-kept" && ! gone task'

fixture busy
echo edit >>"$main/f.txt"
run "$wt" task
expect "refuses while the main checkout has edits" has "default-worktree-busy-skip-merge"
expect "nothing is merged" eval '! on_main new.txt'
expect "the edits survive" grep -q edit "$main/f.txt"

fixture conflict
(cd "$wt" && echo theirs >f.txt && git commit -qam theirs)
record_review "$wt"
(cd "$main" && echo ours >f.txt && git commit -qam ours)
run "$wt" task
expect "a conflict exits non-zero" [ "$code" -ne 0 ]
expect "the main checkout is not left half-merged" clean
expect "the branch survives a conflict" eval '! gone task'

fixture elsewhere
git -C "$main" checkout -q -b other
run "$wt" task
expect "merges when no worktree has main: $out" has "merged-and-deleted: task -> main"
expect "main stays free for the main checkout" git -C "$main" checkout -q main

fixture plain
git -C "$main" checkout -q -b direct
echo d >"$main/d.txt"
write_episode "$main/docs/episodes/direct.md" direct
record_review "$main"
run "$main" direct
expect "the ordinary checkout still merges: $out" has "merged-and-deleted: direct -> main"
expect "and ends on main" [ "$(git -C "$main" branch --show-current)" = main ]

refused() { has "$1" && ! on_main new.txt && ! gone task; }

fixture edited
echo more >>"$wt/new.txt"
run "$wt" task
expect "refuses an uncommitted edit made after review: $out" refused "unreviewed-changes-skip-merge"
expect "names the unreviewed file" has "new.txt"
(cd "$wt" && git commit -qam sneaky)
run "$wt" task
expect "refuses a committed edit made after review" refused "unreviewed-changes-skip-merge"
record_review "$wt"
run "$wt" task
expect "merges once reviewed again: $out" has "merged-and-deleted"
expect "the review record goes with the branch" eval '! git -C "$main" show-ref -q refs/reviewed/task'

fixture added
echo x >"$wt/untracked.py"
run "$wt" task
expect "refuses a new untracked file" refused "unreviewed-changes-skip-merge"

fixture never-reviewed
git -C "$main" update-ref -d refs/reviewed/task
run "$wt" task
expect "refuses code that was never reviewed" refused "unreviewed-changes-skip-merge"

fixture docs-after-review
echo note >>"$wt/docs/episodes/2026-01-01-other-name.md"
echo hi >"$wt/README.md"
run "$wt" task
expect "closeout's own doc edits need no new review: $out" has "merged-and-deleted"

fixture main-moved
(cd "$main" && echo other >other.txt && git add -A && git commit -qm other)
(cd "$wt" && git merge -q --no-edit main)
run "$wt" task
expect "a clean merge of main keeps the review: $out" has "merged-and-deleted"

fixture proof-pending
write_episode "$wt/docs/episodes/2026-01-01-other-name.md" task pending
run "$wt" task
expect "refuses an episode check-episode.sh rejects: $out" refused "proof-incomplete-skip-merge"

fixture proof-missing
printf 'status: closed\nbranch: task\n' >"$wt/docs/episodes/2026-01-01-other-name.md"
run "$wt" task
expect "refuses an episode with no proof" refused "proof-incomplete-skip-merge"

fixture episode-missing
rm "$wt/docs/episodes/2026-01-01-other-name.md"
run "$wt" task
expect "refuses when there is no episode" refused "proof-incomplete-skip-merge"

fixture moved-code
printf 'a() {\n  x\n  y\n  z\n  DELETE\n  x\n  y\n  z\n}\nb() {\n  x\n  y\n  z\n  x\n  y\n  z\n}\n' >"$wt/new.txt"
record_review "$wt"
printf 'a() {\n  x\n  y\n  z\n  x\n  y\n  z\n}\nb() {\n  x\n  y\n  z\n  DELETE\n  x\n  y\n  z\n}\n' >"$wt/new.txt"
run "$wt" task
expect "refuses reviewed code moved somewhere else: $out" refused "unreviewed-changes-skip-merge"

fixture two-episodes
write_episode "$wt/docs/episodes/2026-01-02-second.md" task pending
run "$wt" task
expect "refuses when two episodes claim the branch: $out" refused "proof-incomplete-skip-merge"

fixture same-basename
write_episode "$wt/docs/episodes/2026-01-01-other-name.md" "x/task"
write_episode "$wt/docs/episodes/task.md" "y/task"
run "$wt" task
expect "refuses another branch's episode: $out" refused "proof-incomplete-skip-merge"

fixture branch-comment
sed -i.bak 's/^branch: task/branch: task  # set by new-task/' "$wt/docs/episodes/2026-01-01-other-name.md" && rm "$wt"/docs/episodes/*.bak
run "$wt" task
expect "reads a branch field with a trailing comment: $out" has "merged-and-deleted"

for note in my-notes.md docs/private.md; do
  fixture "stray-${note//[^a-z]/-}"
  echo secret >"$wt/$note"
  run "$wt" task
  expect "refuses the unexpected new file $note: $out" refused "unreviewed-changes-skip-merge"
done

fixture new-memory-doc
mkdir -p "$wt/docs/memory/promotion-drafts" && echo draft >"$wt/docs/memory/promotion-drafts/x.md"
run "$wt" task
expect "closeout may add a promotion draft: $out" has "merged-and-deleted"

fixture hook-edits
printf '#!/bin/sh\necho hooked >>new.txt; git add new.txt\n' >"$main/.git/hooks/pre-commit" && chmod +x "$main/.git/hooks/pre-commit"
echo log >>"$wt/docs/episodes/2026-01-01-other-name.md"
run "$wt" task
expect "refuses code a commit hook changed: $out" refused "unreviewed-changes-skip-merge"

fixture pushed
git init -q --bare "$tmp/remote.git"
git -C "$wt" push -q "$tmp/remote.git" task
git -C "$main" remote add up "$tmp/remote.git" && git -C "$main" fetch -q up && git -C "$wt" branch -q -u up/task
echo log >>"$wt/docs/episodes/2026-01-01-other-name.md"
run "$wt" task
expect "deletes a merged branch that is ahead of its upstream: $out" eval 'has "merged-and-deleted" && gone task'

fixture plain-conflict
git -C "$main" worktree remove --force "$wt" && git -C "$main" checkout -q task
(cd "$main" && echo theirs >f.txt && git commit -qam theirs) && record_review "$main"
(cd "$main" && git checkout -q main && echo ours >f.txt && git commit -qam ours && git checkout -q task)
run "$main" task
expect "a conflict in an ordinary checkout exits non-zero" [ "$code" -ne 0 ]
expect "and leaves it clean, on the task branch" eval 'clean && [ "$(git -C "$main" branch --show-current)" = task ]'

fixture user-files
git -C "$main" worktree remove --force "$wt" && git -C "$main" branch -q -D task && git -C "$main" update-ref -d refs/reviewed/task
mkdir -p "$main/docs/handoff" && echo private >"$main/docs/handoff/note.md" && echo mine >"$main/scratch é.py"
(cd "$main" && bash "$script_dir/../../new-task/scripts/branch-if-git.sh" task >/dev/null 2>&1)
echo new >"$main/new.txt" && write_episode "$main/docs/episodes/t.md" task
git -C "$main" worktree add -q "$main/nested" -b nested
record_review "$main"
echo log >>"$main/docs/episodes/t.md"
run "$main" task
expect "merges around files that were there before the task: $out" eval 'has "merged-and-deleted" && on_main new.txt'
for path in docs/handoff/note.md "scratch é.py" nested; do
  expect "never commits $path" eval '! on_main "$path" && [ -e "$main/$path" ]'
done

fixture new-task-order
git -C "$main" worktree remove --force "$wt" && git -C "$main" branch -q -D task && git -C "$main" update-ref -d refs/reviewed/task
echo private >"$main/say \"hi\".txt" && echo private >"$main/back\\slash.txt"
mkdir -p "$main/docs/plans" && echo plan >"$main/docs/plans/the plan.md" && write_episode "$main/docs/episodes/task.md" task
echo "[plan](../plans/the plan.md)" >>"$main/docs/episodes/task.md"
echo wip >"$main/docs/episodes/wip.md" && echo wip >"$main/docs/plans/wip.md"
(cd "$main" && bash "$branch_script" task >/dev/null 2>&1) && echo new >"$main/new.txt"
expect "the review names what it leaves out" eval '[[ "$(cd "$main" && bash "$script_dir/../../code-review/scripts/review-diff.sh" 2>&1 >/dev/null)" == *slash.txt* ]]'
record_review "$main"
run "$main" task
expect "merges the episode and plan written before branching: $out" eval 'has "merged-and-deleted" && on_main docs/episodes/task.md && on_main "docs/plans/the plan.md"'
expect "never commits the user's oddly named files" eval '! on_main "say \"hi\".txt" && ! on_main "back\\slash.txt"'
expect "never commits another task's episode or plan" eval '! on_main docs/episodes/wip.md && ! on_main docs/plans/wip.md && has docs/episodes/wip.md'
expect "the merge names what it leaves out: $out" has "slash.txt"

fixture resumed
git -C "$main" worktree remove --force "$wt" && git -C "$main" checkout -q task
echo helper >"$main/helper.py" && out="$(cd "$main" && bash "$branch_script" ignored 2>&1)"
expect "resuming names the untracked files it finds: $out" eval 'has "untracked-before-task" && has "helper.py"'
record_review "$main"
run "$main" task
expect "resuming a task keeps its untracked work: $out" on_main helper.py

fixture recreated
git -C "$main" worktree remove --force "$wt"
(cd "$main" && bash "$branch_script" again && git checkout -q main && git branch -D again && echo mine >b.txt) >/dev/null 2>&1
(cd "$main" && bash "$branch_script" again && git checkout -q main && git branch -D again && bash "$branch_script" again/x && echo n >n.txt && bash "$review" "feat: n") >/dev/null 2>&1
expect "a recreated branch gets a fresh list" eval 'git -C "$main" cat-file -e again/x:n.txt && ! git -C "$main" cat-file -e again/x:b.txt 2>/dev/null'

fixture dirty-start
git -C "$main" worktree remove --force "$wt" && echo edit >>"$main/f.txt"
out="$(cd "$main" && bash "$branch_script" other 2>&1)"
expect "says which files already had edits: $out" eval 'has "edited-before-task" && has "f.txt"'

fixture old-episode
(cd "$main" && write_episode docs/episodes/old.md task && git add -A && git commit -qm old)
(cd "$wt" && git merge -q main -m m && sed 's/^branch: task/branch: null/; s/| pass |/| pending |/' docs/episodes/2026-01-01-other-name.md >x && mv x docs/episodes/2026-01-01-other-name.md)
record_review "$wt"
run "$wt" task
expect "refuses an episode from an earlier task: $out" refused "proof-incomplete-skip-merge"

fixture subfolder
mkdir "$wt/sub"
run "$wt/sub" task
expect "running from a subfolder is an error: $out" eval '[ "$code" -ne 0 ] && ! on_main new.txt'

fixture deleted-doc
(cd "$main" && echo rules >docs/RULES.md && git add -A && git commit -qm rules) && git -C "$wt" merge -q main -m m
record_review "$wt" && rm "$wt/docs/RULES.md"
run "$wt" task
expect "refuses a document deleted after the review: $out" refused "unreviewed-changes-skip-merge"

fixture unreviewed-doc
(cd "$wt" && git rm -q new.txt && echo secret >docs/private.md)
git -C "$main" update-ref -d refs/reviewed/task
run "$wt" task
expect "refuses a stray document when nothing was reviewed: $out" refused "unreviewed-changes-skip-merge"

fixture many-files
git -C "$main" worktree remove --force "$wt" && mkdir "$main/lots"
(cd "$main/lots" && seq 3000 | xargs touch)
SECONDS=0
(cd "$main" && bash "$branch_script" lots && echo n >n.txt && bash "$review" "feat: n") >/dev/null 2>&1
expect "3000 untracked files stay quick (${SECONDS}s)" [ "$SECONDS" -lt 10 ]
expect "and stay uncommitted" [ -z "$(git -C "$main" ls-tree lots -- lots)" ]

# A workspace whose docs sit outside the code repository, in a subfolder.
main="$tmp/workspace/app" wt="$tmp/workspace"
mkdir -p "$main" "$wt/docs/episodes" "$wt/.claude" && echo app >"$wt/.claude/code-dir"
(cd "$main" && git init -q -b main && git config user.email t@t.com && git config user.name t && git commit -q --allow-empty -m init)
write_episode "$wt/docs/episodes/task.md" task
out="$(cd "$wt" && bash "$branch_script" task 2>&1)"
expect "branches the code repository of a workspace: $out" [ "$(git -C "$main" branch --show-current)" = task ]
seq 150 >"$main/new.txt"
run "$wt" task
expect "refuses unproven work in a workspace: $out" refused "proof-incomplete-skip-merge"
printf 'branch: task\n\n## Proof\n\n| Done when | Check | Before | After | Result |\n|---|---|---|---|---|\n| works | run | no | yes | pass |\n\nChecked by: subagent\n' >"$wt/docs/episodes/task.md"
run "$wt" task
expect "refuses unreviewed work in a workspace: $out" refused "unreviewed-changes-skip-merge"
mkdir -p "$wt/not-a-repo"
for bad in "" missing not-a-repo .; do
  echo "$bad" >"$wt/.claude/code-dir"
  run "$wt" task
  expect "a code-dir of '$bad' is an error: $out" [ "$code" -ne 0 ]
done
printf 'app \r\n' >"$wt/.claude/code-dir"
record_review "$wt"
run "$wt" task
expect "merges a workspace's code repository: $out" eval 'has "merged-and-deleted" && on_main new.txt'

fixture docs-only
(cd "$wt" && git rm -q new.txt && git commit -qm "drop code")
write_episode "$wt/docs/episodes/2026-01-01-other-name.md" task "n/a: docs only"
git -C "$main" update-ref -d refs/reviewed/task
run "$wt" task
expect "a docs-only task needs neither a review nor a passing check: $out" has "merged-and-deleted"

fixture exploring
sed -i.bak 's/^status: closed/&\nmode: explore/' "$wt/docs/episodes/2026-01-01-other-name.md" && rm "$wt"/docs/episodes/*.bak
run "$wt" task
expect "refuses while the direction is still open: $out" refused "still-exploring-skip-merge"

if [[ "$failures" -gt 0 ]]; then
  echo "$failures assertion(s) failed" >&2
  exit 1
fi
echo "All merge-if-git.sh tests passed."
