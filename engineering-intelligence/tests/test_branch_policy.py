"""Branch workflow policy: agents branch first; develop is minimal; main is strict; hotfixes go back to develop.

Every test runs against a throwaway repository with a local bare "origin", so nothing touches the real repo.
"""

from __future__ import annotations

import importlib.util
import os
import subprocess
import sys
from pathlib import Path
from types import ModuleType

import pytest

REPO_ROOT = Path(__file__).resolve().parents[2]
POLICY_PATH = REPO_ROOT / ".agents" / "hooks" / "branch_policy.py"
GITHOOKS = REPO_ROOT / ".githooks"
ZERO = "0" * 40


def _load_policy() -> ModuleType:
    spec = importlib.util.spec_from_file_location("branch_policy_under_test", POLICY_PATH)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


policy = _load_policy()


def sh(cwd: Path, *args: str) -> str:
    env = {
        **os.environ,
        "GIT_AUTHOR_NAME": "t",
        "GIT_AUTHOR_EMAIL": "t@example.invalid",
        "GIT_COMMITTER_NAME": "t",
        "GIT_COMMITTER_EMAIL": "t@example.invalid",
    }
    env.pop("GIT_DIR", None)
    out = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, env=env, check=True)
    return out.stdout.strip()


def commit(cwd: Path, name: str, text: str = "x") -> str:
    path = cwd / name
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    sh(cwd, "add", name)
    sh(cwd, "commit", "-q", "--no-verify", "-m", f"add {name}")
    return sh(cwd, "rev-parse", "HEAD")


@pytest.fixture
def repo(tmp_path: Path) -> Path:
    """A clone with main and develop pushed to a bare origin, checked out on develop."""
    origin = tmp_path / "origin.git"
    sh(tmp_path, "init", "-q", "--bare", "-b", "main", str(origin))
    work = tmp_path / "work"
    sh(tmp_path, "clone", "-q", str(origin), str(work))
    sh(work, "checkout", "-q", "-b", "main")
    commit(work, "README.md", "hello")
    (work / ".gitignore").write_text("plans/\n")
    sh(work, "add", ".gitignore")
    sh(work, "commit", "-q", "--no-verify", "-m", "ignore plans")
    sh(work, "push", "-q", "--no-verify", "origin", "main")
    sh(work, "checkout", "-q", "-b", "develop")
    sh(work, "push", "-q", "--no-verify", "origin", "develop")
    return work


def git(cwd: Path):
    return policy.run_git(cwd)


# --- classification and staged files --------------------------------------------------------------


def test_classify_branches() -> None:
    assert policy.classify("main") == "main"
    assert policy.classify("develop") == "develop"
    assert policy.classify("hotfix/login-crash") == "hotfix"
    assert policy.classify("feat/x") == "feature"
    assert policy.classify("") == "detached"


def test_staged_code_without_tests() -> None:
    assert policy.staged_code_without_tests(["core/chrome/src/a.ts"])
    assert policy.staged_code_without_tests(["engineering-intelligence/src/x.py", "README.md"])
    assert not policy.staged_code_without_tests(["src/a.ts", "src/a.test.ts"])
    assert not policy.staged_code_without_tests(["src/x.py", "engineering-intelligence/tests/test_x.py"])
    assert not policy.staged_code_without_tests(["core/macos/Sources/A.swift", "core/macos/Tests/ATests.swift"])
    assert not policy.staged_code_without_tests(["docs/a.md", "CLAUDE.md"])
    assert not policy.staged_code_without_tests([])


# --- agents (Claude Code guard) -------------------------------------------------------------------


def test_agents_never_edit_on_develop_or_main(repo: Path) -> None:
    reason = policy.agent_edit_verdict(git(repo), str(repo / "README.md"))
    assert reason and "develop" in reason and "branch" in reason
    sh(repo, "checkout", "-q", "main")
    assert "main" in policy.agent_edit_verdict(git(repo), str(repo / "README.md"))
    sh(repo, "checkout", "-q", "-b", "feat/x")
    assert policy.agent_edit_verdict(git(repo), str(repo / "README.md")) is None


def test_ignored_files_and_merge_resolution_are_allowed_on_develop(repo: Path) -> None:
    assert policy.agent_edit_verdict(git(repo), str(repo / "plans" / "PROGRESS.md")) is None
    sh(repo, "checkout", "-q", "-b", "feat/a")
    commit(repo, "README.md", "from feature")
    sh(repo, "checkout", "-q", "develop")
    commit(repo, "README.md", "from develop")
    subprocess.run(["git", "merge", "feat/a"], cwd=repo, capture_output=True, check=False)
    assert policy.agent_edit_verdict(git(repo), str(repo / "README.md")) is None  # resolving a conflict


def test_agent_commits(repo: Path) -> None:
    (repo / "a.py").write_text("x = 1\n")
    sh(repo, "add", "a.py")
    kind, reason = policy.agent_commit_verdict(git(repo))
    assert kind == "deny" and "develop" in reason
    sh(repo, "checkout", "-q", "-b", "feat/x")
    kind, reason = policy.agent_commit_verdict(git(repo))
    assert kind == "ask" and "test" in reason
    (repo / "tests").mkdir()
    (repo / "tests" / "test_a.py").write_text("def test_a(): pass\n")
    sh(repo, "add", "tests/test_a.py")
    assert policy.agent_commit_verdict(git(repo)) is None


def test_agent_may_commit_a_merge_on_develop(repo: Path) -> None:
    sh(repo, "checkout", "-q", "-b", "feat/a")
    commit(repo, "README.md", "from feature")
    sh(repo, "checkout", "-q", "develop")
    commit(repo, "README.md", "from develop")
    subprocess.run(["git", "merge", "feat/a"], cwd=repo, capture_output=True, check=False)
    (repo / "README.md").write_text("resolved")
    sh(repo, "add", "README.md")
    assert policy.agent_commit_verdict(git(repo)) is None


# --- git pre-commit: develop minimal, main strict -------------------------------------------------


def test_pre_commit_policy(repo: Path) -> None:
    assert policy.commit_verdict(git(repo)) is None  # develop: minimal
    sh(repo, "checkout", "-q", "main")
    assert "main" in policy.commit_verdict(git(repo))
    sh(repo, "checkout", "-q", "-b", "hotfix/x")
    assert policy.commit_verdict(git(repo)) is None


# --- git pre-push ---------------------------------------------------------------------------------


def update(local_ref: str, local_sha: str, remote_ref: str, remote_sha: str) -> tuple[str, str, str, str]:
    return (local_ref, local_sha, remote_ref, remote_sha)


def remote_sha(repo: Path, branch: str) -> str:
    return sh(repo, "rev-parse", f"origin/{branch}")


def passing_audit() -> bool:
    return True


def test_develop_push_is_minimal_but_never_rewrites_history(repo: Path) -> None:
    sh(repo, "checkout", "-q", "-b", "feat/x")
    head = commit(repo, "a.py")
    ok = policy.push_verdicts(
        git(repo),
        "origin",
        [update("refs/heads/feat/x", head, "refs/heads/develop", remote_sha(repo, "develop"))],
        passing_audit,
    )
    assert ok == ([], [])
    sh(repo, "checkout", "-q", "--orphan", "rewrite")
    rogue = commit(repo, "other.txt")
    errors, _ = policy.push_verdicts(
        git(repo),
        "origin",
        [update("refs/heads/rewrite", rogue, "refs/heads/develop", remote_sha(repo, "develop"))],
        passing_audit,
    )
    assert errors and "fast-forward" in errors[0]
    errors, _ = policy.push_verdicts(
        git(repo),
        "origin",
        [update("(delete)", ZERO, "refs/heads/develop", remote_sha(repo, "develop"))],
        passing_audit,
    )
    assert errors and "delete" in errors[0]


def test_main_only_takes_what_develop_has(repo: Path) -> None:
    sh(repo, "checkout", "-q", "-b", "feat/x")
    head = commit(repo, "a.py")
    to_main = update("refs/heads/feat/x", head, "refs/heads/main", remote_sha(repo, "main"))
    errors, _ = policy.push_verdicts(git(repo), "origin", [to_main], passing_audit)
    assert errors and "develop first" in errors[0]
    with_develop = [update("refs/heads/feat/x", head, "refs/heads/develop", remote_sha(repo, "develop")), to_main]
    assert policy.push_verdicts(git(repo), "origin", with_develop, passing_audit) == ([], [])
    sh(repo, "push", "-q", "--no-verify", "origin", "HEAD:develop")
    sh(repo, "fetch", "-q", "origin")
    assert policy.push_verdicts(git(repo), "origin", [to_main], passing_audit) == ([], [])


def test_main_is_strict_about_audit_cleanliness_and_history(repo: Path) -> None:
    head = sh(repo, "rev-parse", "HEAD")
    to_main = update("refs/heads/develop", head, "refs/heads/main", remote_sha(repo, "main"))
    errors, _ = policy.push_verdicts(git(repo), "origin", [to_main], lambda: False)
    assert errors and "security audit" in errors[0]
    (repo / "README.md").write_text("uncommitted")
    errors, _ = policy.push_verdicts(git(repo), "origin", [to_main], passing_audit)
    assert errors and "uncommitted" in errors[0]
    sh(repo, "checkout", "-q", "README.md")
    sh(repo, "checkout", "-q", "--orphan", "rewrite")
    rogue = commit(repo, "other.txt")
    errors, _ = policy.push_verdicts(
        git(repo),
        "origin",
        [update("refs/heads/rewrite", rogue, "refs/heads/main", remote_sha(repo, "main"))],
        passing_audit,
    )
    assert any("fast-forward" in e for e in errors)


def test_hotfix_goes_to_main_and_is_reminded_back_to_develop(repo: Path) -> None:
    sh(repo, "checkout", "-q", "main")
    sh(repo, "checkout", "-q", "-b", "hotfix/crash")
    head = commit(repo, "fix.py")
    errors, notes = policy.push_verdicts(
        git(repo),
        "origin",
        [update("refs/heads/hotfix/crash", head, "refs/heads/main", remote_sha(repo, "main"))],
        passing_audit,
    )
    assert errors == [] and notes and "develop" in notes[0]
    assert "hotfix/crash" in policy.hotfix_backmerge_reminder(git(repo))
    sh(repo, "push", "-q", "--no-verify", "origin", "HEAD:main")
    sh(repo, "checkout", "-q", "develop")
    sh(repo, "merge", "-q", "--no-edit", "--no-verify", "hotfix/crash")
    sh(repo, "push", "-q", "--no-verify", "origin", "develop")
    sh(repo, "checkout", "-q", "hotfix/crash")
    sh(repo, "fetch", "-q", "origin")
    assert policy.hotfix_backmerge_reminder(git(repo)) == ""


def test_policy_can_be_switched_off_for_emergencies(repo: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    sh(repo, "checkout", "-q", "main")
    monkeypatch.setenv("BUTLER_BRANCH_POLICY", "off")
    assert policy.commit_verdict(git(repo)) is None


# --- the Claude Code guard wiring -----------------------------------------------------------------


def _load_guard() -> ModuleType:
    hooks = REPO_ROOT / ".claude" / "hooks"
    sys.path.insert(0, str(hooks))
    spec = importlib.util.spec_from_file_location("pre_tool_guard_branch_test", hooks / "pre_tool_guard.py")
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def test_guard_denies_edits_and_plain_commits_on_develop(repo: Path) -> None:
    guard = _load_guard()
    verdict = guard.check_write({"file_path": str(repo / "src" / "new.py"), "content": "x = 1\n"}, "Write")
    assert verdict and verdict[0] == "deny" and "develop" in verdict[1]
    assert guard.check_command("git commit -m wip", cwd=str(repo))[0] == "deny"
    assert guard.check_command(f"cd {repo} && git commit -m wip", cwd="/")[0] == "deny"
    sh(repo, "checkout", "-q", "-b", "feat/x")
    assert guard.check_write({"file_path": str(repo / "src" / "new.py"), "content": "x = 1\n"}, "Write") is None
    assert guard.check_command("git status", cwd=str(repo)) is None


def test_guard_refuses_ways_around_the_git_hooks() -> None:
    guard = _load_guard()
    for command in (
        "git commit --no-verify -m x",
        "git push --no-verify origin develop",
        "git commit -n -m x",
        "BUTLER_BRANCH_POLICY=off git push origin main",
        "git config core.hooksPath /tmp/none",
        "git -c core.hooksPath=/dev/null push origin main",
    ):
        verdict = guard.check_command(command, cwd="/")
        assert verdict and verdict[0] == "deny", command


def test_guard_allows_prose_that_mentions_the_bypasses() -> None:
    """Regression: a commit message describing the policy was refused as if it ran the bypass."""
    guard = _load_guard()
    heredoc = "git commit -q -F - <<'EOF'\nfeat: deny --no-verify, BUTLER_BRANCH_POLICY=off and core.hooksPath\nEOF\n"
    for command in (
        heredoc,
        'git commit -m "agents may not use --no-verify or BUTLER_BRANCH_POLICY=off"',
        "echo 'set core.hooksPath to .githooks'",
    ):
        assert guard.check_command(command, cwd="/") is None, command
    for command in (
        'export BUTLER_BRANCH_POLICY="off"',
        'bash -c "BUTLER_BRANCH_POLICY=off git push origin main"',
        "git -c 'core.hooksPath=/dev/null' push origin main",
        'eval "git push --no-verify origin main"',
    ):
        verdict = guard.check_command(command, cwd="/")
        assert verdict and verdict[0] == "deny", command


def test_guard_ignores_files_outside_any_repository(tmp_path: Path) -> None:
    guard = _load_guard()
    assert guard.check_write({"file_path": str(tmp_path / "scratch.py"), "content": "x = 1\n"}, "Write") is None


def test_stop_hook_reminds_about_unmerged_hotfixes(repo: Path) -> None:
    hooks = REPO_ROOT / ".claude" / "hooks"
    sys.path.insert(0, str(hooks))
    spec = importlib.util.spec_from_file_location("stop_check_branch_test", hooks / "stop_check.py")
    assert spec and spec.loader
    stop_check = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(stop_check)
    assert stop_check.hotfix_reminder(str(repo)) == ""
    sh(repo, "checkout", "-q", "main")
    sh(repo, "checkout", "-q", "-b", "hotfix/crash")
    commit(repo, "fix.py")
    assert "merged straight back into develop" in stop_check.hotfix_reminder(str(repo))


# --- the git hook scripts themselves --------------------------------------------------------------


def run_hook(name: str, cwd: Path, stdin: str = "", *args: str) -> subprocess.CompletedProcess[str]:
    env = {k: v for k, v in os.environ.items() if k != "BUTLER_BRANCH_POLICY"}
    return subprocess.run(
        [sys.executable, str(GITHOOKS / name), *args],
        cwd=cwd,
        input=stdin,
        capture_output=True,
        text=True,
        env=env,
        check=False,
        timeout=60,
    )


def test_git_hook_scripts(repo: Path) -> None:
    assert run_hook("pre-commit", repo).returncode == 0
    sh(repo, "checkout", "-q", "main")
    refused = run_hook("pre-commit", repo)
    assert refused.returncode == 1 and "main" in refused.stderr
    sh(repo, "checkout", "-q", "-b", "feat/x")
    head = commit(repo, "a.py")
    line = f"refs/heads/feat/x {head} refs/heads/main {remote_sha(repo, 'main')}\n"
    pushed = run_hook("pre-push", repo, line, "origin", "unused-url")
    assert pushed.returncode == 1 and "develop first" in pushed.stderr
    assert os.access(GITHOOKS / "pre-commit", os.X_OK) and os.access(GITHOOKS / "pre-push", os.X_OK)


def test_supervisor_review_is_opt_in_main_only_and_never_blocks(repo: Path) -> None:
    sh(repo, "config", "butler.supervisorReview", "true")
    sh(repo, "checkout", "-q", "-b", "feat/review")
    head = commit(repo, "b.py")
    to_develop = f"refs/heads/feat/review {head} refs/heads/develop {remote_sha(repo, 'develop')}\n"
    pushed = run_hook("pre-push", repo, to_develop, "origin", "unused-url")
    assert pushed.returncode == 0 and "Supervisor review" not in pushed.stderr  # not main: no review
    to_main = f"refs/heads/feat/review {head} refs/heads/main {remote_sha(repo, 'main')}\n"
    refused = run_hook("pre-push", repo, to_main, "origin", "unused-url")
    assert refused.returncode == 1 and "Supervisor review" not in refused.stderr  # a refused push is not reviewed
