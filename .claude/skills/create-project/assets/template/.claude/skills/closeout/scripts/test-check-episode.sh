#!/usr/bin/env bash
# Smoke tests for check-episode.sh. Run directly: bash test-check-episode.sh
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
failures=0
tmp="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT

cd "$tmp" || exit 1
git init -q -b main && git config user.email t@t.com && git config user.name t
mkdir -p docs/episodes tests src data
git commit -q --allow-empty -m init && git checkout -q -b task
episode=docs/episodes/task.md

# check <ready|refused> <description> <before | after | result> [<checked by line>] [<mode>]
check() {
  local want="$1" msg="$2" cells="$3" checked="${4-Checked by: author}" mode="${5-build}" out got=ready
  printf 'mode: %s\n\n## Proof\n\n| Done when | Check | Before | After | Result |\n|---|---|---|---|---|\n| works | `a | b` | %s |\n\n%s\n\n## Log\n| not | a | proof | row |\n' \
    "$mode" "$cells" "$checked" >"$episode"
  out="$(bash "$script_dir/check-episode.sh" "$episode" 2>&1)" || got=refused
  if [[ "$got" != "$want" ]]; then
    echo "FAIL: $msg (expected $want): $out" >&2
    failures=$((failures + 1))
  fi
}

check ready "a docs-only task may have only n/a rows" "| | n/a: docs only"
seq 60 >app.py
check refused "a task that changes code needs a check that passed" "| | n/a: docs only"
check ready "a pass" "no | yes | pass"
check ready "a capitalized pass" "no | yes | Pass"
check ready "a gap the user accepted" "no | unseen | accepted: fine without staging"
for result in pending fail "" "n/a" "passed?" "inconclusive: no staging access"; do
  check refused "result '$result'" "no | yes | $result"
done
check refused "a pass with no Before" "| yes | pass"
check refused "a pass with no After" "no | | pass"
check ready "pipes escaped or in code" 'no | `x | y` or a \| b | pass'
check refused "an empty Before beside an escaped pipe" '| a \| b | pass'
check refused "a row with missing cells" "pass"
for row in "  | works | run | no | yes | fail |" "works | run | no | yes | fail |"; do
  check refused "the extra row '$row'" "no | yes | pass |
$row
| fine | run | no | yes | pass"
done
check refused "a failing row that contains a comment" "no | yes | pass |
| other | run <!-- slow --> | no | no | fail"
check refused "failing rows after a comment marker in code" 'no | yes | pass |
| other | `<!--` | no | no | fail'
check refused "rows behind a comment that never closes" "no | yes | pass |
<!-- note
| other | run | no | no | fail"
check ready "commented-out rows and prose with pipes in code" 'no | yes | pass |
<!-- | example | run | no | no | fail | -->
Ran `a | b` twice.
| more | run | no | yes | pass'
for mode in '"explore"' "'explore'" Explore unsure; do
  check refused "mode $mode" "no | yes | pass" "Checked by: author" "$mode"
done
check ready "a quoted build mode" "no | yes | pass" "Checked by: author" '"build"  # agreed'
check refused "a direction still open" "no | yes | pass" "Checked by: author" explore

for file in tests/big.py src/test_big.py src/big.test.ts data/big.csv uv.lock docs/big.md; do
  seq 500 >"$file"
  check ready "$file does not count toward size" "no | yes | pass"
done
seq 120 >src/big.py
for value in "Checked by: author" "Checked by:" "" "Checked by: author (small task)" \
  "Checked by: me" "Checked by: **author**" "Checked by: the author" "Checked by: main agent"; do
  check refused "a large change with '$value'" "no | yes | pass" "$value"
done
for value in "Checked by: subagent" "Checked by: author (no subagents available)"; do
  check ready "a large change with '$value'" "no | yes | pass" "$value"
done

rm src/big.py && git add -A && git commit -qm base && git branch -f main
git mv app.py renamed.py
check ready "a rename is not a large change" "no | yes | pass"
mkdir -p test-utils "tests/é" && seq 120 >"tests/é/é.py"
check ready "a test path with an accent does not count" "no | yes | pass"
seq 120 >test-utils/prod.py
check refused "a folder that only starts with test counts" "no | yes | pass"

if [[ "$failures" -gt 0 ]]; then
  echo "$failures assertion(s) failed" >&2
  exit 1
fi
echo "All check-episode.sh tests passed."
