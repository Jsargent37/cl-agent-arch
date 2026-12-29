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

# Episodes are flat, so drop any branch prefix (codex/2026-01-01-x -> 2026-01-01-x).
episode_file="docs/episodes/${current_branch##*/}.md"
# A worktree's branch may not be named after its episode: find it by its branch: field.
if [[ ! -f "$episode_file" ]]; then
  by_field="$(grep -lxF "branch: $current_branch" docs/episodes/*.md 2>/dev/null | head -n 1 || true)"
  episode_file="${by_field:-$episode_file}"
fi
if [[ ! -f "$episode_file" ]]; then
  echo "proof-incomplete-skip-merge: no episode file for '$current_branch' (looked for $episode_file)"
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

if ! readiness="$(bash "$script_dir/check-episode.sh" "$episode_file")"; then
  case "$readiness" in
    still-exploring*) echo "still-exploring-skip-merge: ${readiness#*: }" ;;
    *) printf 'proof-incomplete-skip-merge:\n%s\n' "$readiness" ;;
  esac
  exit 0
fi

# What merges must be the code the last passing review saw.
reviewed_ref="refs/reviewed/$current_branch"
base="$(task_base HEAD)"
now="$(working_tree_id)"
if ! git show-ref --verify --quiet "$reviewed_ref"; then
  if ! code_diff "$base" "$now" --quiet; then
    echo "unreviewed-changes-skip-merge: no passing code-review is recorded for '$current_branch'"
    exit 0
  fi
elif [[ "$(code_fingerprint "$(task_base "$reviewed_ref")" "$reviewed_ref")" != "$(code_fingerprint "$base" "$now")" ]]; then
  echo "unreviewed-changes-skip-merge: code changed since the last passing code-review:"
  code_diff "$reviewed_ref" "$now" --name-only
  exit 0
fi

# Git allows a branch in only one worktree, so when another one has the default branch, merge there.
merge_dir="$(worktree_holding "$default_branch")"
if [[ -n "$merge_dir" ]]; then
  if [[ -n "$(git -C "$merge_dir" status --porcelain --untracked-files=no)" ]] \
    || git -C "$merge_dir" rev-parse -q --verify MERGE_HEAD >/dev/null; then
    echo "default-worktree-busy-skip-merge: '$default_branch' is checked out in $merge_dir with unfinished changes, refusing to merge/delete"
    exit 0
  fi
fi

if has_uncommitted_changes; then
  git add -A
  git commit -m "chore: closeout - commit remaining changes on $current_branch"
  echo "committed-remaining-changes"
fi

if [[ -n "$merge_dir" ]]; then
  if ! git -C "$merge_dir" merge --no-ff "$current_branch" -m "Merge branch '$current_branch'"; then
    # Never leave someone else's checkout half-merged. MERGE_HEAD was absent above, so it is ours.
    if git -C "$merge_dir" rev-parse -q --verify MERGE_HEAD >/dev/null; then
      git -C "$merge_dir" merge --abort
    fi
    echo "error: could not merge '$current_branch' into '$default_branch' in $merge_dir; nothing was merged." >&2
    echo "Merge '$default_branch' into '$current_branch' here, resolve and test, then run this again." >&2
    exit 1
  fi
  branch_delete_flag="-d"
elif git show-ref --verify --quiet "refs/heads/$default_branch"; then
  git checkout "$default_branch"
  git merge --no-ff "$current_branch" -m "Merge branch '$current_branch'"
  branch_delete_flag="-d"
else
  git branch "$default_branch"
  git checkout "$default_branch"
  branch_delete_flag="-D"
fi

if [[ "$no_delete" -eq 1 ]]; then
  echo "merged-and-kept: $current_branch -> $default_branch"
else
  # Git can't delete a checked-out branch, so step off it first.
  [[ -z "$merge_dir" ]] || git checkout -q --detach "$default_branch"
  git branch "$branch_delete_flag" "$current_branch"
  git update-ref -d "$reviewed_ref"
  echo "merged-and-deleted: $current_branch -> $default_branch"
fi

# Don't keep the default branch checked out in a linked worktree: that blocks the main checkout.
if in_linked_worktree && [[ "$(git rev-parse --abbrev-ref HEAD)" == "$default_branch" ]]; then
  git checkout -q --detach
fi
