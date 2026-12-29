#!/usr/bin/env bash
# Smoke tests for merge-if-git.sh. Run directly: bash test-merge-if-git.sh
set -uo pipefail
export LIFECYCLE_CODE_DIR=.  # the fixtures are plain repos, even in projects whose code is in a subfolder

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
merge="$script_dir/merge-if-git.sh"
review="$script_dir/../../code-review/scripts/code-review-commit.sh"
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
