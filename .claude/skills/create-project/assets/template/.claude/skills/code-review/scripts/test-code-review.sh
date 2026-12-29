#!/usr/bin/env bash
# Smoke tests for the code-review scripts. Run directly: bash test-code-review.sh
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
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
diff_has() { [[ "$(bash "$script_dir/review-diff.sh")" == *"$1"* ]]; }
commit_reviewed() { bash "$script_dir/code-review-commit.sh" "$1" >/dev/null; }
reviewed_is_head() { [[ "$(git rev-parse -q --verify "refs/reviewed/$1")" == "$(git rev-parse HEAD)" ]]; }

cd "$tmp" || exit 1
expect "outside git, says so" diff_has "not-a-git-repo"

git init -q -b main && git config user.email t@t.com && git config user.name t
echo base >base.txt && git add -A && git commit -qm init
echo direct >>base.txt
expect "on main, shows uncommitted work" diff_has "+direct"
commit_reviewed "chore: direct"
expect "on main, records no review" eval '! git show-ref -q refs/reviewed/main'

git checkout -q -b task
echo committed >a.txt && git add -A && git commit -qm a
echo staged >b.txt && git add b.txt
echo unstaged >>base.txt
echo untracked >c.txt
for word in committed staged unstaged untracked; do
  expect "shows $word work" diff_has "+$word"
done
only_a="$(bash "$script_dir/review-diff.sh" --stat -- a.txt)"
expect "limits the diff to the given paths" eval '[[ "$only_a" == *a.txt* && "$only_a" != *c.txt* ]]'
expect "leaves the index alone" [ "$(git diff --cached --name-only)" = b.txt ]

commit_reviewed "feat: work"
expect "records the reviewed commit" reviewed_is_head task
expect "still shows work once committed" diff_has "+committed"

echo later >d.txt && git add -A && git commit -qm later
commit_reviewed "unused message"
expect "records a review of already committed work" reviewed_is_head task

if [[ "$failures" -gt 0 ]]; then
  echo "$failures assertion(s) failed" >&2
  exit 1
fi
echo "All code-review script tests passed."
