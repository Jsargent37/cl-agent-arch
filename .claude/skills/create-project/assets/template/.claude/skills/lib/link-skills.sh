#!/usr/bin/env bash
# Link every .claude/skills/<name>/ into .agents/skills/, where Codex looks for skills.
# Usage, from the project root: bash .claude/skills/lib/link-skills.sh
# Safe to rerun. Needed after a clone or new worktree on Windows, where git can't check out
# symlinks by default; elsewhere the committed links already work.
set -euo pipefail

if [[ ! -d ".claude/skills" ]]; then
  echo "error: must be run from the project root (.claude/skills/ must exist)" >&2
  exit 1
fi

on_windows=0
[[ "${OS:-}" == "Windows_NT" ]] && on_windows=1

# make_junction <link> <target>: Windows directory link that needs no admin rights.
make_junction() {
  local link="$PWD/$1" target="$PWD/$2"
  if command -v cygpath >/dev/null 2>&1; then
    link="$(cygpath -w "$link")"
    target="$(cygpath -w "$target")"
  fi
  cmd //c mklink //J "$link" "$target" >/dev/null
}

mkdir -p .agents/skills
for skill in .claude/skills/*/; do
  [[ -f "$skill/SKILL.md" ]] || continue
  name="$(basename "$skill")"
  link=".agents/skills/$name"
  target="../../.claude/skills/$name"
  [[ -d "$link" ]] && continue

  # Windows git checks a symlink out as a text file holding its target.
  if [[ -f "$link" && "$(cat "$link")" == "$target" ]]; then
    rm "$link"
  elif [[ -e "$link" || -L "$link" ]]; then
    echo "skip  $link (something else is there)" >&2
    continue
  fi

  if [[ "$on_windows" -eq 1 ]]; then
    make_junction "$link" ".claude/skills/$name"
  else
    ln -s "$target" "$link"
  fi
  echo "link  $link"
done

# Git sees a junction as a folder of files. Keep this copy's junctions out of its commits.
if [[ "$on_windows" -eq 1 && -e ".git" ]]; then
  exclude="$(git rev-parse --git-path info/exclude)"
  mkdir -p "$(dirname "$exclude")"
  grep -qxF '/.agents/' "$exclude" 2>/dev/null || printf '\n/.agents/\n' >>"$exclude"
  git ls-files -z .agents/skills | git update-index -z --skip-worktree --stdin
fi
