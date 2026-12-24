#!/usr/bin/env bash
# Smoke tests for link-skills.sh. Run directly: bash test-link-skills.sh
# Windows is simulated: `cmd` is stubbed to copy the folder, which is how git sees a junction.
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script="$script_dir/link-skills.sh"
failures=0

check() {
  local message="$1"
  shift
  if ! "$@"; then
    echo "FAIL: $message" >&2
    failures=$((failures + 1))
  fi
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
unset OS

mkdir -p "$tmp/bin"
cat >"$tmp/bin/cmd" <<'STUB'
#!/usr/bin/env bash
# called as: cmd //c mklink //J <link> <target>
cp -R "$5" "$4"
STUB
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$2"\n' >"$tmp/bin/cygpath"
chmod +x "$tmp/bin/cmd" "$tmp/bin/cygpath"
on_windows() { OS=Windows_NT PATH="$tmp/bin:$PATH" bash "$script"; }

repo="$tmp/repo"
mkdir -p "$repo/.claude/skills/one" "$repo/.claude/skills/lib"
echo x >"$repo/.claude/skills/one/SKILL.md"
echo x >"$repo/.claude/skills/lib/helper.sh"
cd "$repo" || exit 1
git init -q && git config user.email t@t.com && git config user.name t

bash "$script" >/dev/null
check "links a skill" test -L .agents/skills/one -a -f .agents/skills/one/SKILL.md
check "leaves out folders without a SKILL.md" test ! -e .agents/skills/lib
check "a second run changes nothing" test -z "$(bash "$script")"
git add -A && git commit -qm init

git clone -q "$repo" "$tmp/clone"
check "a clone has working links" test -f "$tmp/clone/.agents/skills/one/SKILL.md"

git clone -q -c core.symlinks=false "$repo" "$tmp/win"
cd "$tmp/win" || exit 1
check "the simulated Windows clone starts with a text file" test -f .agents/skills/one
on_windows >/dev/null
check "Windows: replaces the text file" test -f .agents/skills/one/SKILL.md
check "Windows: git status stays clean" test -z "$(git status --porcelain)"
check "Windows: a second run changes nothing" test -z "$(on_windows)"
git worktree add -q -b other "$tmp/win-tree" 2>/dev/null
cd "$tmp/win-tree" || exit 1
on_windows >/dev/null
check "Windows: works in a worktree" test -f .agents/skills/one/SKILL.md -a -z "$(git status --porcelain)"

cd "$repo" || exit 1
rm .agents/skills/one && echo mine >.agents/skills/one
bash "$script" >/dev/null 2>&1
check "never replaces a file it doesn't recognize" grep -qx mine .agents/skills/one

if [[ "$failures" -gt 0 ]]; then
  echo "$failures assertion(s) failed" >&2
  exit 1
fi
echo "All link-skills.sh tests passed."
