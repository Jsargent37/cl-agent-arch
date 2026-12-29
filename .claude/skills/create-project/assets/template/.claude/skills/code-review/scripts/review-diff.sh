#!/usr/bin/env bash
# Prints everything the current task changed: committed, staged, unstaged and
# untracked work since it left the default branch.
# Usage: review-diff.sh [<git diff option>...] [-- <path>...]   e.g. review-diff.sh --stat -- src
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/git-common.sh
source "$script_dir/../../lib/git-common.sh"

require_git_repo_or_exit "review diff"

if git rev-parse -q --verify HEAD >/dev/null; then
  base="$(task_base HEAD)"
else
  base="$(git hash-object -t tree /dev/null)"
fi
report_left_out
options=()
while [[ $# -gt 0 && "$1" != "--" ]]; do
  options+=("$1")
  shift
done
[[ $# -eq 0 ]] || shift
git diff ${options[@]+"${options[@]}"} "$base" "$(working_tree_id)" -- "$@"
