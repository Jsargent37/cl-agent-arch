#!/usr/bin/env bash
# Smoke tests for merge-if-git.sh. Run directly: bash test-merge-if-git.sh
set -uo pipefail
export LIFECYCLE_CODE_DIR=.  # the fixtures are plain repos, even in projects whose code is in a subfolder

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
merge="$script_dir/merge-if-git.sh"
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

# fixture <name>: a repo on main, plus a linked worktree on branch "task" with one commit.
fixture() {
  main="$tmp/$1" wt="$tmp/$1-wt"
  mkdir -p "$main/docs/episodes"
  (
    cd "$main" && git init -q -b main && git config user.email t@t.com && git config user.name t
    echo base >f.txt && echo "x" >docs/episodes/base.md && git add -A && git commit -qm init
    git worktree add -q -b task "$wt" && cd "$wt"
    printf 'status: closed\nbranch: task\n' >docs/episodes/2026-01-01-other-name.md
    echo new >new.txt && git add -A && git commit -qm work
  )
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
run "$main" direct
expect "the ordinary checkout still merges: $out" has "merged-and-deleted: direct -> main"
expect "and ends on main" [ "$(git -C "$main" branch --show-current)" = main ]

if [[ "$failures" -gt 0 ]]; then
  echo "$failures assertion(s) failed" >&2
  exit 1
fi
echo "All merge-if-git.sh tests passed."
