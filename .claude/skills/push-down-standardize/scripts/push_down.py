#!/usr/bin/env python3
"""Push template changes down to sibling projects with a three-way merge.

Each project records the toolkit commit its template files came from in
`.claude/template-base.json`. For every template file, that commit's version is
the base, the current commit's version is the update, and the project's file is
the local side. Local edits are kept; overlapping edits are reported and the
project's file is left alone.

Usage:
  push_down.py                      show what would change in every project
  push_down.py --apply [NAME ...]   apply it (git projects: on a new branch, one commit)
  push_down.py --mark-synced NAME   record the current commit, after resolving conflicts by hand
  push_down.py --init COMMIT NAME   start tracking a project whose files came from COMMIT
"""

from __future__ import annotations

import argparse
import datetime
import functools
import json
import os
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

TOOLKIT = Path(__file__).resolve().parents[4]
TEMPLATE = ".claude/skills/create-project/assets/template"
BASE_FILE = ".claude/template-base.json"
# Written once by the project's owner, so the template never updates them.
PROJECT_OWNED = {"README.md", "docs/BACKLOG.md", ".claude/settings.local.json"}
# new-task fills this one per task, so scaffold.sh copies it unsubstituted.
UNSUBSTITUTED = {"docs/episodes/_TEMPLATE.md"}


@dataclass
class Plan:
    """What a push-down would do to one project."""

    writes: dict[str, tuple[bytes, int]] = field(default_factory=dict)
    deletes: list[str] = field(default_factory=list)
    conflicts: list[str] = field(default_factory=list)
    kept: list[str] = field(default_factory=list)


def git(cwd: Path, *args: str) -> bytes:
    """Run git in `cwd` and return stdout; raise with git's message on failure."""
    done = subprocess.run(["git", "-C", str(cwd), *args], capture_output=True, check=False)
    if done.returncode:
        raise RuntimeError(f"git {' '.join(args)}: {done.stderr.decode().strip()}")
    return done.stdout


@functools.cache
def raw_template(commit: str) -> dict[str, tuple[bytes, int]]:
    """Return {path: (content, mode)} for the template at `commit`, without project-owned files."""
    files = {}
    listing = git(TOOLKIT, "ls-tree", "-r", "-z", commit, "--", f"{TEMPLATE}/").decode()
    for row in filter(None, listing.split("\0")):
        meta, path = row.split("\t", 1)
        mode, _, blob = meta.split()
        rel = path.removeprefix(f"{TEMPLATE}/")
        if rel in PROJECT_OWNED or rel.endswith(".gitkeep"):
            continue
        files[rel] = (git(TOOLKIT, "cat-file", "blob", blob), 0o755 if mode == "100755" else 0o644)
    return files


def template_files(commit: str, name: str) -> dict[str, tuple[bytes, int]]:
    """Return the template at `commit` with the project's name filled in."""
    return {
        rel: (content if rel in UNSUBSTITUTED else content.replace(b"{{PROJECT_NAME}}", name.encode()), mode)
        for rel, (content, mode) in raw_template(commit).items()
    }


def merge(local: bytes, base: bytes, update: bytes) -> bytes | None:
    """Three-way merge; None when both sides changed the same lines."""
    with tempfile.TemporaryDirectory() as tmp:
        paths = [Path(tmp, side) for side in ("local", "base", "update")]
        for path, content in zip(paths, (local, base, update)):
            path.write_bytes(content)
        done = subprocess.run(["git", "merge-file", "-p", *map(str, paths)], capture_output=True, check=False)
    return done.stdout if done.returncode == 0 else None


def build_plan(project: Path, base: dict, update: dict) -> Plan:
    """Compare one project's files against the base and updated template."""
    plan = Plan()
    for rel in sorted(base.keys() | update.keys()):
        old, new = base.get(rel), update.get(rel)
        if old == new:
            continue
        path = project / rel
        local = path.read_bytes() if path.is_file() else None
        if new is None:
            if local is None:
                continue
            if local == old[0]:
                plan.deletes.append(rel)
            else:
                plan.conflicts.append(f"{rel}: removed from the template, but edited here")
        elif local is None:
            if old is None:
                plan.writes[rel] = new
            else:
                plan.kept.append(f"{rel}: this project deleted it, so the update was skipped")
        elif local != new[0]:
            merged = new[0] if old and local == old[0] else merge(local, old[0] if old else b"", new[0])
            if merged is None:
                plan.conflicts.append(f"{rel}: edited here and in the template")
            elif rel.endswith(".json") and not is_json(merged):
                plan.conflicts.append(f"{rel}: merging would produce invalid JSON")
            elif merged != local:
                plan.writes[rel] = (merged, new[1])
    return plan


def is_json(content: bytes) -> bool:
    """Tell whether `content` parses as JSON."""
    try:
        json.loads(content)
    except ValueError:
        return False
    return True


def write_plan(project: Path, plan: Plan) -> None:
    """Write the plan's files, and link any new skill into .agents/skills/."""
    for rel, (content, mode) in plan.writes.items():
        path = project / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
        path.chmod(mode)
    for rel in plan.deletes:
        (project / rel).unlink()
    for skill in (project / ".claude/skills").glob("*/SKILL.md"):
        link = project / ".agents/skills" / skill.parent.name
        if link.parent.is_dir() and not link.is_symlink() and not link.exists():
            if os.name == "nt":  # symlinks need admin rights there; scaffold.sh uses junctions too
                subprocess.run(["cmd", "/c", "mklink", "/J", str(link), str(skill.parent)], check=True)
            else:
                link.symlink_to(f"../../.claude/skills/{skill.parent.name}")


def episode(branch: str, today: str, commit: str, plan: Plan) -> str:
    """Return a short episode file recording this push-down."""
    touched = "".join(f"- `{rel}`\n" for rel in [*plan.writes, *plan.deletes])
    template = git(TOOLKIT, "show", f"{commit}:{TEMPLATE}/docs/episodes/_TEMPLATE.md").decode()
    headings = [line for line in template.splitlines() if line.startswith("#")]
    text = {
        "## Goal / Scope": f"Bring this project up to toolkit commit `{commit[:7]}`. No application changes.\n",
        "## Plan": "Run the toolkit's `push-down-standardize` script, then the project's tooling checks.\n",
        "## Proof": (
            "| Done when | Check | Before | After | Result |\n|---|---|---|---|---|\n"
            "| The updated tooling works in this project | The checks in `push-down-standardize` step 4 |  |  | pending |\n"
            "\nChecked by: toolkit tests\n"
        ),
        "## Files touched": touched,
    }
    body = "\n".join(f"{line}\n{text.get(line, '')}" for line in headings if not line.startswith("# "))
    return (
        f"---\ntags: [episode]\ndate: {today}\nsession: template-sync\nstatus: active\n"
        f"branch: {branch}\nrelated: []\nsignals: []\n---\n\n# {today} — template-sync\n\n{body}"
    )


def record_task_start(project: Path, branch: str) -> None:
    """List the untracked files where the project's merge script looks, so it leaves them alone."""
    listing = git(project, "-c", "core.quotePath=false", "ls-files", "--others", "--exclude-standard")
    path = project / git(project, "rev-parse", "--git-common-dir").decode().strip() / "task-start" / branch.replace("/", "%2F")
    path.parent.mkdir(exist_ok=True)
    path.write_bytes(listing)


def commit_on_branch(project: Path, record: dict, commit: str, plan: Plan) -> str:
    """Apply the plan on a new branch of a clean git project and commit it."""
    if git(project, "status", "--porcelain", "--untracked-files=no"):
        raise RuntimeError("has uncommitted changes; commit them first")
    current = git(project, "branch", "--show-current").decode().strip()
    if current not in ("main", "master"):
        raise RuntimeError(f"is on '{current}', not its default branch")
    today = datetime.date.today().isoformat()
    slug = f"{today}-template-sync"
    n = 2
    while (project / f"docs/episodes/{slug}.md").exists():
        slug, n = f"{today}-template-sync-{n}", n + 1
    branch = record.get("branch_prefix", "") + slug
    git(project, "checkout", "-q", "-b", branch)
    record_task_start(project, branch)
    write_plan(project, plan)
    (project / f"docs/episodes/{slug}.md").write_text(episode(branch, today, commit, plan))
    save_record(project, record, commit, plan)
    links = [str(p.relative_to(project)) for p in (project / ".agents/skills").glob("*") if p.is_symlink()]
    paths = [*plan.writes, *plan.deletes, f"docs/episodes/{slug}.md", BASE_FILE]
    # Some projects ignore .agents/, so only add links git will accept.
    paths += [p for p in links if subprocess.run(["git", "-C", str(project), "check-ignore", "-q", p], check=False).returncode]
    git(project, "add", "--", *paths)
    git(project, "commit", "-q", "-m", f"chore: sync with toolkit template {commit[:7]}")
    return branch


def save_record(project: Path, record: dict, commit: str, plan: Plan | None = None) -> None:
    """Record `commit` as the new base, unless conflicts are still open."""
    if plan is None or not plan.conflicts:
        record["template_commit"] = commit
    (project / BASE_FILE).write_text(json.dumps(record, indent=2) + "\n")


def push(project: Path, commit: str, apply: bool) -> bool:
    """Show or apply one project's update. Return False if it needs attention."""
    record = json.loads((project / BASE_FILE).read_text())
    if record["template_commit"] == commit:
        print(f"{project.name}: up to date")
        return True
    name = record["project_name"]
    plan = build_plan(project, template_files(record["template_commit"], name), template_files(commit, name))
    where = "would change"
    if apply and (plan.writes or plan.deletes):
        if (project / ".git").exists():
            where = f"committed on {commit_on_branch(project, record, commit, plan)}"
        else:
            write_plan(project, plan)
            save_record(project, record, commit, plan)
            where = "written in place (no git)"
    print(f"{project.name}: {len(plan.writes)} updated, {len(plan.deletes)} deleted ({where})")
    for mark, rows in (("~", plan.writes), ("-", plan.deletes), ("kept", plan.kept), ("CONFLICT", plan.conflicts)):
        for row in rows:
            print(f"  {mark} {row}")
    return not plan.conflicts


def main() -> int:
    """Parse arguments and run the chosen action."""
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("names", nargs="*", metavar="NAME", help="project folders (default: every tracked project)")
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--mark-synced", action="store_true")
    parser.add_argument("--init", metavar="COMMIT")
    parser.add_argument("--projects-dir", type=Path, default=TOOLKIT)
    args = parser.parse_args()

    if git(TOOLKIT, "status", "--porcelain", "--", TEMPLATE):
        print("error: the template has uncommitted changes; commit them first", file=sys.stderr)
        return 2
    # The last commit that touched the template, so unrelated toolkit commits don't cause churn.
    commit = git(TOOLKIT, "log", "-1", "--format=%H", "--", TEMPLATE).decode().strip()
    names = args.names or sorted(p.parents[1].name for p in args.projects_dir.glob(f"*/{BASE_FILE}"))
    if (args.init or args.mark_synced) and not args.names:
        parser.error("name the project")

    clean = True
    for name in names:
        project = args.projects_dir / name
        try:
            if args.init:
                base = git(TOOLKIT, "rev-parse", "--verify", f"{args.init}^{{commit}}").decode().strip()
                save_record(project, {"project_name": name}, base)
                print(f"{name}: tracking from {base[:7]}")
            elif args.mark_synced:
                save_record(project, json.loads((project / BASE_FILE).read_text()), commit)
                print(f"{name}: marked as synced with {commit[:7]}")
            else:
                clean &= push(project, commit, args.apply)
        except (RuntimeError, OSError, KeyError, ValueError) as error:
            print(f"{name}: SKIPPED, {error}", file=sys.stderr)
            clean = False
    return 0 if clean else 1


if __name__ == "__main__":
    sys.exit(main())
