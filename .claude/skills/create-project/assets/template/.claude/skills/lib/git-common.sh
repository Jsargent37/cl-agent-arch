#!/usr/bin/env bash
# Shared git helpers sourced by new-task/closeout/code-review's scripts.
# Not meant to be executed directly.

# require_git_repo_or_exit <action-description>
# Exits 0 with a "not-a-git-repo: skipping <action>" message if the current
# directory isn't a git repo root. Uses -e, not -d: in a worktree .git is a file.
require_git_repo_or_exit() {
  if [[ ! -e ".git" ]]; then
    echo "not-a-git-repo: skipping $1"
    exit 0
  fi
}

# resolve_default_branch
# Echoes the repo's default branch: origin/HEAD's target if set, else the
# first of main/master that exists locally, else "main" (brand-new repo).
resolve_default_branch() {
  local default_branch
  default_branch="$(git symbolic-ref refs/remotes/origin/HEAD 2>/dev/null | sed 's|refs/remotes/origin/||' || true)"
  if [[ -z "$default_branch" ]]; then
    if git show-ref --verify --quiet refs/heads/main 2>/dev/null; then
      default_branch="main"
    elif git show-ref --verify --quiet refs/heads/master 2>/dev/null; then
      default_branch="master"
    else
      default_branch="main"
    fi
  fi
  echo "$default_branch"
}

# worktree_holding <branch>
# Echoes the path of the worktree that has <branch> checked out, or nothing.
worktree_holding() {
  git worktree list --porcelain | awk -v ref="branch refs/heads/$1" \
    '/^worktree /{path=substr($0, 10)} $0==ref{print path; exit}'
}

# in_linked_worktree
# Returns success (0) in a worktree made by `git worktree add`, not the main checkout.
in_linked_worktree() {
  [[ "$(git rev-parse --absolute-git-dir)" != "$(cd "$(git rev-parse --git-common-dir)" && pwd -P)" ]]
}

# has_uncommitted_changes
# Returns success (0) if there are any staged, unstaged, or untracked changes.
has_uncommitted_changes() {
  ! git diff --quiet || ! git diff --cached --quiet || [[ -n "$(git ls-files --others --exclude-standard)" ]]
}

# task_base <commit>
# Echoes the commit where <commit>'s line of work left the default branch, or
# git's empty tree when there is no default branch yet.
task_base() {
  local name ref
  name="$(resolve_default_branch)"
  for ref in "refs/heads/$name" "refs/remotes/origin/$name"; do
    if git show-ref --verify --quiet "$ref"; then
      git merge-base "$1" "$ref" && return
    fi
  done
  git hash-object -t tree /dev/null
}

# working_tree_id
# Echoes a tree holding everything on disk, untracked files included. Uses a
# scratch index so the caller's staged changes are not disturbed.
working_tree_id() {
  local scratch
  scratch="$(mktemp -d)"
  cp "$(git rev-parse --git-path index)" "$scratch/index" 2>/dev/null || true
  GIT_INDEX_FILE="$scratch/index" git add -A
  GIT_INDEX_FILE="$scratch/index" git write-tree
  rm -rf "$scratch"
}

# code_diff <from> <to> [<git diff option>...]
# Diffs two trees, leaving out the project's own Markdown (docs/ and the repo
# root), which closeout edits after the review.
code_diff() {
  local from="$1" to="$2"
  shift 2
  git diff --no-color --no-ext-diff --no-textconv --no-renames "$@" "$from" "$to" -- \
    . ':(exclude,glob)docs/**/*.md' ':(exclude,glob)*.md'
}

# code_fingerprint <from> <to>
# Hashes a code_diff without blob ids and line numbers, so merging the default
# branch in does not change it unless it touched the same code.
code_fingerprint() {
  code_diff "$1" "$2" --binary | LC_ALL=C sed -e '/^index /d' -e '/^@@ /d' | git hash-object --stdin
}
