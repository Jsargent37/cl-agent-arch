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
check refused "a direction still open" "no | yes | pass" "Checked by: author" explore

for file in tests/big.py src/test_big.py src/big.test.ts data/big.csv uv.lock docs/big.md; do
  seq 500 >"$file"
  check ready "$file does not count toward size" "no | yes | pass"
done
seq 120 >src/big.py
for value in "Checked by: author" "Checked by:" "" "Checked by: author (small task)"; do
  check refused "a large change with '$value'" "no | yes | pass" "$value"
done
for value in "Checked by: subagent" "Checked by: author (no subagents available)"; do
  check ready "a large change with '$value'" "no | yes | pass" "$value"
done

if [[ "$failures" -gt 0 ]]; then
  echo "$failures assertion(s) failed" >&2
  exit 1
fi
echo "All check-episode.sh tests passed."
