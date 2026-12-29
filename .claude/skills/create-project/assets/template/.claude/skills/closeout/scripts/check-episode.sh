#!/usr/bin/env bash
# Checks that an episode is ready to close: its direction is settled, every row
# of its Proof table has an acceptable result, and a large change was checked by
# someone other than its author.
# Usage: check-episode.sh <episode-file>   (run from the project root)
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/git-common.sh
source "$script_dir/../../lib/git-common.sh"

MAX_SELF_CHECKED_LINES=100

if [[ $# -ne 1 || -z "$1" ]]; then
  echo "Usage: check-episode.sh <episode-file>" >&2
  exit 2
fi
episode="$1"
if [[ ! -f "$episode" ]]; then
  echo "proof-incomplete: episode file not found: $episode"
  exit 1
fi
enter_code_repo
[[ "$episode" == /* || "$PWD" == "$project_root" ]] || episode="$project_root/$episode"

episode_mode() {
  awk '
    /^## / { exit }
    sub(/^mode:[ \t]*/, "") { sub(/[ \t]+#.*$/, ""); gsub(/["\047 \t\r]/, ""); print tolower($0); exit }' "$episode"
}

# An episode from before modes existed has none, and counts as build.
mode="$(episode_mode)"
if [[ -n "$mode" && "$mode" != "build" ]]; then
  echo "still-exploring: agree the direction with the user, then set 'mode: build' in $episode (now '$mode')"
  exit 1
fi

# Echoes result=<Result cell> for each Proof row, or a complaint in its place
# when the row can't be read. Pipes that are escaped or in backticks are text.
proof_results() {
  awk '
    function mask_code(line,   code, out) {
      gsub(/\\\|/, "/", line)
      while (match(line, /`[^`]*`/)) {
        code = substr(line, RSTART, RLENGTH)
        gsub(/[|`<>]/, "/", code)
        out = out substr(line, 1, RSTART - 1) code
        line = substr(line, RSTART + RLENGTH)
      }
      return out line
    }
    function without_comments(line,   at, out) {
      while (1) {
        at = index(line, in_comment ? "-->" : "<!--")
        if (!in_comment) out = out (at ? substr(line, 1, at - 1) : line)
        if (!at) return out
        line = substr(line, at + (in_comment ? 3 : 4))
        in_comment = !in_comment
      }
    }
    function close_section() {
      if (in_proof && in_comment) print "result=unreadable: a <!-- comment in Proof is never closed"
      in_comment = 0
    }
    END { close_section() }
    { sub(/\r$/, "") }
    /^## / { close_section(); in_proof = ($0 ~ /^## Proof[ \t]*$/); next }
    in_proof {
      row = without_comments(mask_code($0))
      gsub(/^[ \t]+|[ \t]+$/, "", row)
      if (row !~ /\|/) next
      if (row ~ /-/ && row ~ /^[|: \t-]+$/) next
      cells = split(row, cell, /[ \t]*\|[ \t]*/)
      if (row !~ /^\|.*\|$/ || cells != 7) { print "result=unreadable: a row needs exactly 5 cells between pipes"; next }
      result = tolower(cell[6])
      if (result == "result" && !header++) next
      if (result == "pass" && (cell[4] == "" || cell[5] == "")) result = "pass, but Before or After is empty"
      print "result=" result
    }' "$episode"
}

changes_code() {
  [[ -e .git ]] && git rev-parse -q --verify HEAD >/dev/null || return 1
  ! code_diff "$(task_base HEAD)" "$(working_tree_id)" --quiet
}

changed_code_lines() {
  [[ -e .git ]] && git rev-parse -q --verify HEAD >/dev/null || { echo 0; return; }
  code_diff "$(task_base HEAD)" "$(working_tree_id)" --find-renames --numstat | awk -F '\t' '
    $3 ~ /(^|\/)tests?\/|(^|\/)test[_-][^\/]*$|[._-](test|spec)\.[^\/]*$|\.(csv|tsv|json|lock)$/ { next }
    { lines += $1 + $2 }
    END { print lines + 0 }'
}

checked_by() {
  awk '
    { sub(/\r$/, "") }
    /^## / { in_proof = ($0 ~ /^## Proof[ \t]*$/) }
    in_proof && sub(/^Checked by:[ \t]*/, "") { sub(/[ \t]+$/, ""); print tolower($0); exit }' "$episode"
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
if [[ "$lines" -gt "$MAX_SELF_CHECKED_LINES" ]]; then
  case "$checker" in
    "subagent" | "author (no subagents available)" | "toolkit tests") ;;
    *)
      echo "proof-incomplete: $lines lines of code changed (over $MAX_SELF_CHECKED_LINES), so a subagent that didn't write them must run the checks; then set 'Checked by: subagent' in $episode (now '$checker')"
      exit 1
      ;;
  esac
fi
echo "episode-ready: $rows proof row(s)"
