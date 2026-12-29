"""Tests for push_down.py. Run: uv run --no-project --with pytest pytest <this file>."""

import json
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

SCRIPT = Path(__file__).with_name("push_down.py")
TEMPLATE = ".claude/skills/create-project/assets/template"
SKILL = ".claude/skills/demo/SKILL.md"


def git(cwd, *args):
    cfg = ["-c", "user.name=t", "-c", "user.email=t@t.com"]
    return subprocess.run(["git", "-C", str(cwd), *cfg, *args], check=True, capture_output=True, text=True).stdout.strip()


def put(root, files):
    for rel, text in files.items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)


@pytest.fixture(autouse=True)
def git_identity(monkeypatch):
    for role in ("AUTHOR", "COMMITTER"):
        monkeypatch.setenv(f"GIT_{role}_NAME", "t")
        monkeypatch.setenv(f"GIT_{role}_EMAIL", "t@t.com")


@pytest.fixture
def world(tmp_path):
    """A toolkit with a small template, and one project scaffolded from it."""
    kit = tmp_path / "projects"
    script = kit / ".claude/skills/push-down-standardize/scripts/push_down.py"
    script.parent.mkdir(parents=True)
    shutil.copy(SCRIPT, script)
    lines = "".join(f"line {i}\n" for i in range(12))
    put(kit / TEMPLATE, {SKILL: lines, "AGENTS.md": "# {{PROJECT_NAME}}\n" + lines, "gone.md": "x\n",
                         "docs/episodes/_TEMPLATE.md": "# {{DATE}}\n## Goal / Scope\n## Files touched\n"})
    git(kit, "init", "-q", "-b", "main")
    (kit / ".gitignore").write_text("/app/\n/plain/\n")
    git(kit, "add", "-A")
    git(kit, "commit", "-qm", "one")
    for name in ("app", "plain"):
        put(kit / name, {SKILL: lines, "AGENTS.md": f"# {name}\n" + lines, "gone.md": "x\n", "docs/episodes/a.md": "a"})
        (kit / name / ".agents/skills").mkdir(parents=True)
        run(kit, "--init", "HEAD", name)
    git(kit / "app", "init", "-q", "-b", "main")
    git(kit / "app", "add", "-A")
    git(kit / "app", "commit", "-qm", "start")
    return kit


def run(kit, *args):
    script = kit / ".claude/skills/push-down-standardize/scripts/push_down.py"
    return subprocess.run([sys.executable, str(script), *args], capture_output=True, text=True, check=False)


def update(kit, files=None, delete=()):
    put(kit / TEMPLATE, files or {})
    for rel in delete:
        (kit / TEMPLATE / rel).unlink()
    git(kit, "add", "-A")
    git(kit, "commit", "-qm", "two")


def edit(path, old, new):
    path.write_text(path.read_text().replace(old, new))


def template_text(kit, old, new, rel=SKILL):
    return (kit / TEMPLATE / rel).read_text().replace(old, new)


def test_dry_run_changes_nothing(world):
    update(world, {SKILL: template_text(world, "line 1\n", "LINE 1\n")})
    done = run(world)
    assert "app: 1 updated" in done.stdout and done.returncode == 0
    assert git(world / "app", "status", "--porcelain") == ""
    assert "LINE 1" not in (world / "plain" / SKILL).read_text()


def test_local_edit_survives_and_name_is_filled_in(world):
    edit(world / "app/AGENTS.md", "line 10\n", "ours\n")
    git(world / "app", "commit", "-qam", "local")
    update(world, {"AGENTS.md": template_text(world, "line 1\n", "LINE 1\n", "AGENTS.md")})
    assert run(world, "--apply", "app").returncode == 0
    text = (world / "app/AGENTS.md").read_text()
    assert text.startswith("# app\n") and "ours\n" in text and "LINE 1\n" in text


def test_git_project_gets_a_branch_and_main_is_untouched(world):
    before = git(world / "app", "rev-parse", "main")
    update(world, {SKILL: "new\n", ".claude/skills/extra/SKILL.md": "extra\n"}, delete=["gone.md"])
    (world / "app/untracked.txt").write_text("mine")
    run(world, "--apply", "app")
    app = world / "app"
    assert git(app, "rev-parse", "main") == before
    branch = git(app, "branch", "--show-current")
    assert branch.endswith("-template-sync")
    assert f"branch: {branch}" in (app / f"docs/episodes/{branch}.md").read_text()
    assert not (app / "gone.md").exists()
    assert (app / ".agents/skills/extra").is_symlink()
    assert git(app, "status", "--porcelain") == "?? untracked.txt"
    branch = git(app, "branch", "--show-current").replace("/", "%2F")
    assert (app / ".git/task-start" / branch).read_text() == "untracked.txt\n"
    assert "up to date" in run(world, "app").stdout


def test_overlapping_edit_is_reported_and_left_alone(world):
    edit(world / "plain" / SKILL, "line 1\n", "ours\n")
    update(world, {SKILL: template_text(world, "line 1\n", "theirs\n"), "new.md": "n\n"})
    base = json.loads((world / "plain/.claude/template-base.json").read_text())
    done = run(world, "--apply", "plain")
    assert done.returncode == 1 and "CONFLICT" in done.stdout
    text = (world / "plain" / SKILL).read_text()
    assert "ours\n" in text and "<<<<" not in text
    assert (world / "plain/new.md").exists()
    assert json.loads((world / "plain/.claude/template-base.json").read_text()) == base
    run(world, "--mark-synced", "plain")
    assert "up to date" in run(world, "plain").stdout


def test_edited_file_is_not_deleted_and_deleted_file_is_not_restored(world):
    (world / "plain/gone.md").write_text("edited\n")
    (world / "plain" / SKILL).unlink()
    update(world, {SKILL: "new\n"}, delete=["gone.md"])
    done = run(world, "--apply", "plain")
    assert (world / "plain/gone.md").exists() and "CONFLICT gone.md" in done.stdout
    assert not (world / "plain" / SKILL).exists() and "kept" in done.stdout


def test_dirty_project_is_skipped(world):
    update(world, {SKILL: "new\n"})
    (world / "app/gone.md").write_text("editing\n")
    done = run(world, "--apply", "app")
    assert done.returncode == 1 and "uncommitted" in done.stderr
    assert git(world / "app", "branch", "--show-current") == "main"
