#!/usr/bin/env bash
# Shared git helpers sourced by new-task/closeout/code-review's scripts.
# Not meant to be executed directly.

# enter_code_repo
# Moves to the code repository and sets project_root and episodes_dir. Usually
# that is the project root; .claude/code-dir names the subfolder when it isn't.
enter_code_repo() {
  local code_dir
  refuse_subfolder
  project_root="$PWD" episodes_dir="docs/episodes"
  [[ -f ".claude/code-dir" ]] || return 0
  code_dir="$(sed 's/[[:space:]]*$//' .claude/code-dir)"
  episodes_dir="$project_root/docs/episodes"
  if [[ -z "$code_dir" || ! -e "$code_dir/.git" ]]; then
    echo "error: .claude/code-dir names '$code_dir', which isn't a git repository" >&2
    exit 1
  fi
  cd "$code_dir"
}

# refuse_subfolder
# Exits 1 in a subfolder of a git project. A project with its own docs/episodes
# may sit untracked inside another repo, so that one is left alone.
refuse_subfolder() {
  if [[ ! -e ".git" && ! -d "docs/episodes" ]] && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "error: run this from the project root, $(git rev-parse --show-toplevel)" >&2
    exit 1
  fi
}

# require_git_repo_or_exit <action-description>
# Exits 0 with a "not-a-git-repo: skipping <action>" message if the project's
# code isn't at a git repo root. Uses -e, not -d: in a worktree .git is a file.
require_git_repo_or_exit() {
  enter_code_repo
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
# Run from the worktree's root, where git prints both paths the same way.
in_linked_worktree() {
  [[ "$(git rev-parse --git-dir)" != "$(git rev-parse --git-common-dir)" ]]
}

# task_start_file <branch>
# Echoes where the untracked files that predate <branch>'s task are listed.
task_start_file() {
  echo "$(git rev-parse --git-common-dir)/task-start/${1//\//%2F}"
}

untracked_files() {
  git -c core.quotePath=false ls-files --others --exclude-standard
}

# record_task_start <branch>
# Lists the files that are untracked now, so the task's commits leave them alone.
# new-task writes the episode and its plan before it branches, so <branch>'s
# episode and the plans it names are not listed.
record_task_start() {
  local list episode="$episodes_dir/${1##*/}.md"
  list="$(task_start_file "$1")"
  mkdir -p "$(dirname "$list")"
  [[ -f "$episode" ]] || episode=/dev/null
  untracked_files | awk '
    FILENAME == ARGV[1] { text = text $0 "\n"; next }
    $0 == ARGV[1] { next }
    /^docs\/(.*\/)?plans\// { name = $0; sub(/.*\//, "", name); if (index(text, name)) next }
    { print }' "$episode" - >"$list"
}

# select_untracked <task|outside>
# Echoes the untracked files that are the task's, or those that are not: files
# that were there before it began, and other checkouts nested in this one.
select_untracked() {
  local list
  list="$(task_start_file "$(git symbolic-ref -q --short HEAD || true)")"
  [[ -f "$list" ]] || list=/dev/null
  untracked_files | awk -v want="$1" '
    FILENAME == ARGV[1] { before[$0]; next }
    { kind = ($0 in before || /\/"?$/) ? "outside" : "task" }
    kind == want' "$list" -
}

report_left_out() {
  local files
  files="$(select_untracked outside)"
  [[ -z "$files" ]] || printf 'left-out: there before this task, so not part of it (git add one to include it):\n%s\n' "$files" >&2
}

stage_task_changes() {
  local files
  git add -u
  files="$(select_untracked task)"
  [[ -z "$files" ]] || printf '%s\n' "$files" | GIT_LITERAL_PATHSPECS=1 git add --pathspec-from-file=-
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
# Echoes a tree of the task's files as they are on disk. Uses a scratch index so
# the caller's staged changes are not disturbed.
working_tree_id() {
  local scratch
  scratch="$(mktemp -d)"
  cp "$(git rev-parse --git-path index)" "$scratch/index" 2>/dev/null || true
  GIT_INDEX_FILE="$scratch/index" stage_task_changes
  GIT_INDEX_FILE="$scratch/index" git write-tree
  rm -rf "$scratch"
}

# code_diff <from> <to> [<git diff option>...]
# Diffs two trees, leaving out the documents closeout edits after the review.
code_diff() {
  local from="$1" to="$2"
  shift 2
  git -c core.quotePath=false diff --no-color --no-ext-diff --no-textconv --no-renames "$@" "$from" "$to" -- \
    . ':(exclude,glob)docs/**/*.md' ':(exclude)README.md'
}

# reviewed_tree <reviewed-commit>
# Echoes the tree the task should have now if nothing changed since the review:
# the reviewed one, plus whatever was merged in from the default branch since.
# Fails when that merge needed decisions no review has seen.
reviewed_tree() {
  local base merged
  base="$(task_base HEAD)"
  if [[ "$(task_base "$1")" == "$base" ]]; then
    git rev-parse "$1^{tree}"
  else
    merged="$(git merge-tree --write-tree "$1" "$base" 2>/dev/null)" && echo "$merged"
  fi
}

# unreviewed_files <reviewed-commit> <tree>
# Echoes the files in <tree> the review didn't see. Closeout may edit any
# document in docs/, but only create the ones its own steps write, and delete none.
unreviewed_files() {
  local expected
  if ! expected="$(reviewed_tree "$1")"; then
    echo "(the default branch was merged in since the review, and git can't redo that merge by itself)"
    return
  fi
  code_diff "$expected" "$2" --name-only
  git -c core.quotePath=false diff --no-renames --diff-filter=A --name-only "$expected" "$2" -- \
    ':(glob)docs/**/*.md' ':(exclude)docs/episodes' ':(exclude)docs/memory' \
    ':(exclude)docs/INDEX.md' ':(exclude)docs/BACKLOG.md'
  git -c core.quotePath=false diff --no-renames --diff-filter=D --name-only "$expected" "$2" -- \
    ':(glob)docs/**/*.md' README.md
}
