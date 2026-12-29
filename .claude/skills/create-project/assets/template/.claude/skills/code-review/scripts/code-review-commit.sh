#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/git-common.sh
source "$script_dir/../../lib/git-common.sh"

# Called after a passing /code-review to commit all changes and record that this
# branch was reviewed at that commit, which merge-if-git.sh checks before merging.
# Usage: code-review-commit.sh "<commit-message>"
# The commit message should describe what was changed, not just that a review passed.

if [[ $# -lt 1 || -z "$1" ]]; then
  echo "Usage: code-review-commit.sh \"<commit-message>\"" >&2
  echo "  Provide a descriptive message summarizing what was changed." >&2
  exit 2
fi

commit_message="$1"

require_git_repo_or_exit "commit"

record_review() {
  local branch
  branch="$(git symbolic-ref -q --short HEAD || true)"
  if [[ -n "$branch" && "$branch" != "$(resolve_default_branch)" ]]; then
    git update-ref "refs/reviewed/$branch" HEAD
    echo "Recorded review of $branch at $(git rev-parse --short HEAD)"
  fi
}

reviewed="$(working_tree_id)"
stage_task_changes
if git diff --cached --quiet; then
  echo "Nothing to commit — everything in this task is already committed."
else
  git commit -m "$commit_message"
  echo "Committed: $commit_message"
fi
report_left_out

if [[ "$(git rev-parse 'HEAD^{tree}')" != "$reviewed" ]]; then
  echo "error: a commit hook changed the files, so no review is recorded; review them and run this again" >&2
  exit 1
fi
record_review
