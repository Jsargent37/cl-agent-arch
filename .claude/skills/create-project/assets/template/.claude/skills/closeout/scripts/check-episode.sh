#!/usr/bin/env bash
# Checks that an episode is ready to close: its direction is settled, every row
# of its Proof table has an acceptable result, and a large change was checked by
# someone other than its author.
# Usage: check-episode.sh <episode-file>   (run from the project root)
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/git-common.sh
source "$script_dir/../../lib/git-common.sh"

# Above this many changed lines of code, the author can't be the one who checks the work.
SELF_CHECK_LIMIT=100

if [[ $# -ne 1 || -z "$1" ]]; then
  echo "Usage: check-episode.sh <episode-file>" >&2
  exit 2
fi
episode="$1"
if [[ ! -f "$episode" ]]; then
  echo "proof-incomplete: episode file not found: $episode"
  exit 1
fi

if grep -Eq '^mode: *explore' "$episode"; then
  echo "still-exploring: agree the direction with the user, then set 'mode: build' in $episode"
  exit 1
fi

# Echoes the Result cell of each Proof row, skipping the table's two header lines.
# Cells are counted from the right because a Check may itself contain a pipe.
proof_results() {
  awk '
    { sub(/\r$/, "") }
    /^## / { in_proof = ($0 ~ /^## Proof[ \t]*$/); next }
    in_proof && /^\|/ && ++line > 2 {
      sub(/[ \t]*\|[ \t]*$/, "")
      n = split($0, cell, /[ \t]*\|[ \t]*/)
      result = tolower(cell[n])
      if (result == "pass" && (cell[n-1] == "" || cell[n-2] == "")) result = "pass, but Before or After is empty"
      print "result=" result
    }' "$episode"
}

changes_code() {
  [[ -e .git ]] && git rev-parse -q --verify HEAD >/dev/null || return 1
  ! code_diff "$(task_base HEAD)" "$(working_tree_id)" --quiet
}

# Echoes how many lines of code the task changed, leaving out tests, data and lock files.
changed_code_lines() {
  [[ -e .git ]] && git rev-parse -q --verify HEAD >/dev/null || { echo 0; return; }
  code_diff "$(task_base HEAD)" "$(working_tree_id)" --numstat | awk -F '\t' '
    $3 !~ /(^|\/)tests?\/|(^|\/)test[_-]|[._-](test|spec)\.|\.(csv|tsv|json|lock)$/ { n += $1 + $2 }
    END { print n + 0 }'
}

# Echoes the Proof section's "Checked by:" value.
checked_by() {
  awk '
    { sub(/\r$/, "") }
    /^## / { in_proof = ($0 ~ /^## Proof[ \t]*$/) }
    in_proof && sub(/^Checked by:[ \t]*/, "") { print tolower($0); exit }' "$episode"
}

rows=0 demonstrated=0 unsettled=0
while IFS= read -r row; do
  rows=$((rows + 1))
  result="${row#result=}"
  if [[ "$result" == "pass" || "$result" =~ ^accepted:\ .+ ]]; then
    demonstrated=$((demonstrated + 1))
  elif [[ ! "$result" =~ ^n/a:\ .+ ]]; then
    echo "proof-incomplete: row $rows of $episode has result '${result}'"
    unsettled=1
  fi
done < <(proof_results)

if [[ "$rows" -eq 0 ]]; then
  echo "proof-incomplete: $episode has no rows in its '## Proof' table"
  exit 1
fi
[[ "$unsettled" -eq 0 ]] || exit 1
if [[ "$demonstrated" -eq 0 ]] && changes_code; then
  echo "proof-incomplete: this task changes code, so $episode needs at least one check that passed"
  exit 1
fi

lines="$(changed_code_lines)"
checker="$(checked_by)"
if [[ "$lines" -gt "$SELF_CHECK_LIMIT" && "$checker" != "author (no subagents available)" ]] \
  && [[ -z "$checker" || "$checker" == author* ]]; then
  echo "proof-incomplete: $lines lines of code changed (over $SELF_CHECK_LIMIT), so a subagent that didn't write them must run the checks; then set 'Checked by: subagent' in $episode"
  exit 1
fi
echo "episode-ready: $rows proof row(s)"
