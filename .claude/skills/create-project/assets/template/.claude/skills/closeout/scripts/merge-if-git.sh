#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=../../lib/git-common.sh
source "$script_dir/../../lib/git-common.sh"

# Usage: merge-if-git.sh [--no-delete] [<recorded-branch-name>]
# <recorded-branch-name> is the active episode's `branch:` frontmatter value (the
# {date}-{slug} branch new-task's branch-if-git.sh created for this task). Only
# merges+deletes when the CURRENT branch matches it exactly -- refuses otherwise.
# --no-delete merges but keeps the task branch instead of deleting it.
no_delete=0
recorded_branch=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --no-delete) no_delete=1; shift ;;
    *)
      # Only the first positional arg counts, matching the old ${1:-} behavior.
      if [[ -z "$recorded_branch" ]]; then
        recorded_branch="$1"
      fi
      shift
      ;;
  esac
done

require_git_repo_or_exit "branch merge"

if ! git symbolic-ref -q HEAD >/dev/null; then
  echo "detached-head-skip-merge: HEAD is detached, refusing to merge/delete"
  exit 0
fi

current_branch="$(git rev-parse --abbrev-ref HEAD)"

default_branch="$(resolve_default_branch)"

if [[ "$current_branch" == "$default_branch" ]]; then
  echo "already-on-default-branch: skipping merge/cleanup"
  exit 0
fi

if [[ -z "$recorded_branch" || "$recorded_branch" == "null" ]]; then
  echo "no-recorded-branch-skip-merge: episode has no recorded branch, refusing to merge/delete '$current_branch'"
  exit 0
fi

if [[ "$current_branch" != "$recorded_branch" ]]; then
  echo "current-branch-mismatch-skip-merge: current branch '$current_branch' != episode's recorded branch '$recorded_branch', refusing to merge/delete"
  exit 0
fi

episodes_for_branch() {
  awk -v branch="$1" '
    FNR == 1 { in_header = 1 }
    /^## / { in_header = 0 }
    in_header && sub(/^branch:[ \t]*/, "") {
      sub(/[ \t]+#.*$/, ""); gsub(/["\047 \t\r]/, "")
      if ($0 == branch) print FILENAME
    }' "$episodes_dir"/*.md 2>/dev/null || true
}

episode_file="$(episodes_for_branch "$current_branch")"
if [[ -z "$episode_file" ]]; then
  echo "proof-incomplete-skip-merge: no episode in $episodes_dir has 'branch: $current_branch'"
  exit 0
elif [[ "$episode_file" == *$'\n'* ]]; then
  printf "proof-incomplete-skip-merge: several episodes have 'branch: %s'; keep it only on this task's:\n%s\n" "$current_branch" "$episode_file"
  exit 0
elif [[ "$PWD" == "$project_root" ]] && git diff --quiet "$(task_base HEAD)" "$(working_tree_id)" -- "$episode_file"; then
  echo "proof-incomplete-skip-merge: $episode_file is not among this task's changes. If it is from an earlier task, set 'branch: $current_branch' on this task's episode instead; if it is this task's, git add it"
  exit 0
else
  # Episode status is only ever 'active' (template default) or 'closed' (set
  # by closeout step 3) -- see docs/episodes/_TEMPLATE.md.
  if grep -q '^status: active' "$episode_file"; then
    echo "warning: $episode_file has not been finalized (status is not 'closed') -- closeout step 3 should finalize it before merging" >&2
  fi
  if grep -q 'TODO:' "$episode_file"; then
    echo "warning: $episode_file still has unresolved TODO: markers -- closeout step 7 should resolve them before merging" >&2
  fi
fi

if ! readiness="$(cd "$project_root" && bash "$script_dir/check-episode.sh" "$episode_file")"; then
  case "$readiness" in
    still-exploring*) echo "still-exploring-skip-merge: ${readiness#*: }" ;;
    *) printf 'proof-incomplete-skip-merge:\n%s\n' "$readiness" ;;
  esac
  exit 0
fi

reviewed_ref="refs/reviewed/$current_branch"
last_reviewed="$reviewed_ref"
git show-ref --verify --quiet "$reviewed_ref" || last_reviewed="$(task_base HEAD)"

# refuse_unreviewed <tree>
# Ends the script unless <tree> is what the last passing code-review saw.
refuse_unreviewed() {
  local files
  files="$(unreviewed_files "$last_reviewed" "$1")"
  if [[ -n "$files" ]]; then
    printf 'unreviewed-changes-skip-merge: no passing code-review has seen these changes:\n%s\n' "$files"
    exit 0
  fi
}

report_left_out
refuse_unreviewed "$(working_tree_id)"

# Git allows a branch in only one worktree, so when another one has the default branch, merge there.
merge_dir="$(worktree_holding "$default_branch")"
if [[ -n "$merge_dir" ]]; then
  if [[ -n "$(git -C "$merge_dir" status --porcelain --untracked-files=no)" ]] \
    || git -C "$merge_dir" rev-parse -q --verify MERGE_HEAD >/dev/null; then
    echo "default-worktree-busy-skip-merge: '$default_branch' is checked out in $merge_dir with unfinished changes, refusing to merge/delete"
    exit 0
  fi
fi

stage_task_changes
if ! git diff --cached --quiet; then
  git commit -m "chore: closeout - commit remaining changes on $current_branch"
  echo "committed-remaining-changes"
  # A commit hook may have edited the files.
  refuse_unreviewed 'HEAD^{tree}'
fi

report_failed_merge() {
  echo "error: could not merge '$current_branch' into '$default_branch'; nothing was merged." >&2
  echo "Merge '$default_branch' into '$current_branch' here, resolve, review and test, then run this again." >&2
  exit 1
}

if [[ -n "$merge_dir" ]]; then
  if ! git -C "$merge_dir" merge --no-ff "$current_branch" -m "Merge branch '$current_branch'"; then
    # Never leave someone else's checkout half-merged. MERGE_HEAD was absent above, so it is ours.
    if git -C "$merge_dir" rev-parse -q --verify MERGE_HEAD >/dev/null; then
      git -C "$merge_dir" merge --abort
    fi
    report_failed_merge
  fi
elif git show-ref --verify --quiet "refs/heads/$default_branch"; then
  git checkout "$default_branch"
  if ! git merge --no-ff "$current_branch" -m "Merge branch '$current_branch'"; then
    git merge --abort || true
    git checkout "$current_branch"
    report_failed_merge
  fi
else
  git branch "$default_branch"
  git checkout "$default_branch"
fi

if [[ "$no_delete" -eq 1 ]]; then
  echo "merged-and-kept: $current_branch -> $default_branch"
else
  # Git can't delete a checked-out branch, so step off it first.
  [[ -z "$merge_dir" ]] || git checkout -q --detach "$default_branch"
  git merge-base --is-ancestor "$current_branch" "$default_branch"
  # -d would refuse a merged branch that is ahead of its remote copy.
  git branch -D "$current_branch"
  rm -f "$(task_start_file "$current_branch")"
  git update-ref -d "$reviewed_ref"
  echo "merged-and-deleted: $current_branch -> $default_branch"
fi

# Don't keep the default branch checked out in a linked worktree: that blocks the main checkout.
if in_linked_worktree && [[ "$(git rev-parse --abbrev-ref HEAD)" == "$default_branch" ]]; then
  git checkout -q --detach
fi
