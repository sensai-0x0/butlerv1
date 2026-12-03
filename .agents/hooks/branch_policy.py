"""Butler branch workflow policy. Stdlib only; shared by the Claude Code guard and the git hooks.

Workflow (`.claude/rules/collaboration.md`):
  * Work happens on a feature branch or worktree, never on `develop` or `main`. Tests come with code.
  * Features merge into `develop`. `main` only receives what `develop` already has.
  * Hotfixes branch from `main`, go to `main` directly, and are merged straight back into `develop`.

Strictness differs by audience and target:
  * Agents (Claude Code guard): may not edit or make ordinary commits on `develop` or `main`;
    committing source without tests asks the human first.
  * Everyone (git hooks), `develop` = minimal: only deleting it or rewriting its history is refused.
  * Everyone (git hooks), `main` = strict: no direct commits except merges; pushes must be
    fast-forwards from `develop` (or a `hotfix/*` branch) with a clean tree and a passing security audit.

Emergency switch for people, not agents: BUTLER_BRANCH_POLICY=off (the agent guard refuses it).
"""

from __future__ import annotations

import os
import re
import subprocess
from collections.abc import Callable, Sequence
from pathlib import Path

MAIN = "main"
DEVELOP = "develop"
HOTFIX_PREFIX = "hotfix/"
ENV_SWITCH = "BUTLER_BRANCH_POLICY"
ZERO_SHA = "0" * 40
GIT_TIMEOUT_S = 10

CODE_SUFFIXES = frozenset({".py", ".ts", ".tsx", ".js", ".mjs", ".swift"})
TEST_PATH_RE = re.compile(
    r"(^|/)(tests?|Tests|__tests__)/|(^|/)test_[^/]+\.py$|_test\.py$|\.(test|spec)\.[jt]sx?$|Tests?\.swift$"
)

Git = Callable[[Sequence[str]], tuple[int, str]]
Audit = Callable[[], bool]
PushUpdate = tuple[str, str, str, str]  # local_ref, local_sha, remote_ref, remote_sha


def run_git(cwd: Path | str) -> Git:
    """A git runner bound to `cwd`: returns (exit code, stripped stdout)."""

    def _git(args: Sequence[str]) -> tuple[int, str]:
        try:
            out = subprocess.run(
                ["git", *args], cwd=str(cwd), capture_output=True, text=True, timeout=GIT_TIMEOUT_S, check=False
            )
        except (OSError, subprocess.TimeoutExpired):
            return 1, ""
        return out.returncode, out.stdout.strip()

    return _git


def enabled() -> bool:
    return os.environ.get(ENV_SWITCH, "").strip().lower() != "off"


def classify(branch: str) -> str:
    if not branch:
        return "detached"
    if branch in (MAIN, DEVELOP):
        return branch
    return "hotfix" if branch.startswith(HOTFIX_PREFIX) else "feature"


def current_branch(git: Git) -> str:
    code, out = git(["symbolic-ref", "--short", "-q", "HEAD"])
    return out if code == 0 else ""


def resolving(git: Git) -> bool:
    """A merge, cherry-pick or rebase is in progress (conflict resolution is allowed anywhere)."""
    for ref in ("MERGE_HEAD", "CHERRY_PICK_HEAD"):
        if git(["rev-parse", "-q", "--verify", ref])[0] == 0:
            return True
    for name in ("rebase-merge", "rebase-apply"):
        code, path = git(["rev-parse", "--git-path", name])
        if code == 0 and path and Path(path).exists():
            return True
    return False


def is_ancestor(git: Git, older: str, newer: str) -> bool:
    return git(["merge-base", "--is-ancestor", older, newer])[0] == 0


def staged_paths(git: Git) -> list[str]:
    code, out = git(["diff", "--cached", "--name-only", "--diff-filter=ACMR"])
    return [p for p in out.splitlines() if p] if code == 0 else []


def staged_code_without_tests(paths: Sequence[str]) -> bool:
    is_test = [bool(TEST_PATH_RE.search(p)) for p in paths]
    has_code = any(Path(p).suffix in CODE_SUFFIXES and not t for p, t in zip(paths, is_test, strict=True))
    return has_code and not any(is_test)


# --- agents (Claude Code PreToolUse guard) ---------------------------------------------------------

BRANCH_FIRST = (
    "Agents never work directly on `{branch}`. Create a branch or worktree from develop first "
    "(`git switch -c feat/<name> origin/develop`), work and commit there, then merge into develop."
)


def agent_edit_verdict(git: Git, file_path: str) -> str | None:
    """Deny reason when an agent edits a tracked or new file while `develop` or `main` is checked out."""
    if not enabled():
        return None
    branch = current_branch(git)
    if classify(branch) not in (MAIN, DEVELOP) or resolving(git):
        return None
    if file_path and git(["check-ignore", "-q", file_path])[0] == 0:
        return None  # gitignored local files (plans/, .butler-intelligence/) are not branch work
    return BRANCH_FIRST.format(branch=branch)


def agent_commit_verdict(git: Git) -> tuple[str, str] | None:
    if not enabled():
        return None
    branch = current_branch(git)
    if classify(branch) in (MAIN, DEVELOP) and not resolving(git):
        return "deny", BRANCH_FIRST.format(branch=branch)
    if staged_code_without_tests(staged_paths(git)):
        return "ask", (
            "This commit stages source code but no tests. The workflow is test-first: add or update the "
            "tests that cover this change, or confirm that none are needed."
        )
    return None


# --- git pre-commit ---------------------------------------------------------------------------------


def commit_verdict(git: Git) -> str | None:
    """`develop` is minimal (any commit). `main` is strict: merges only."""
    if not enabled():
        return None
    if current_branch(git) == MAIN and not resolving(git):
        return (
            "Direct commits to main are not allowed. Commit on a feature branch and merge into develop, "
            "or use a hotfix/<name> branch from main for urgent fixes."
        )
    return None


# --- git pre-push -----------------------------------------------------------------------------------


def _branch(ref: str) -> str:
    return ref.removeprefix("refs/heads/")


def _non_ff(git: Git, update: PushUpdate) -> bool:
    _, local_sha, _, remote_sha = update
    return remote_sha != ZERO_SHA and not is_ancestor(git, remote_sha, local_sha)


def _main_provenance_ok(git: Git, remote: str, update: PushUpdate, updates: Sequence[PushUpdate]) -> bool:
    local_ref, local_sha, _, _ = update
    if _branch(local_ref).startswith(HOTFIX_PREFIX):
        return True
    if is_ancestor(git, local_sha, f"refs/remotes/{remote}/{DEVELOP}"):
        return True
    return any(
        _branch(u[2]) == DEVELOP and is_ancestor(git, local_sha, u[1]) for u in updates if u is not update
    )


def _main_errors(git: Git, remote: str, update: PushUpdate, updates: Sequence[PushUpdate], audit: Audit) -> list[str]:
    errors: list[str] = []
    if _non_ff(git, update):
        errors.append("main only accepts fast-forward pushes; history on main is never rewritten.")
    if not _main_provenance_ok(git, remote, update, updates):
        errors.append(
            "main only takes what develop already has. Push to develop first (or in the same push), "
            "or push from a hotfix/<name> branch for an urgent fix."
        )
    code, dirty = git(["status", "--porcelain", "--untracked-files=no"])
    if code != 0 or dirty:
        errors.append("You have uncommitted changes. Commit or stash them before updating main.")
    if not audit():
        errors.append("The security audit failed. Run .agents/skills/butler-security-audit/scripts/security_audit.py.")
    return errors


def push_verdicts(
    git: Git, remote: str, updates: Sequence[PushUpdate], audit: Audit
) -> tuple[list[str], list[str]]:
    """(errors that refuse the push, notes to print) for the ref updates git passes to pre-push."""
    if not enabled():
        return [], []
    errors: list[str] = []
    notes: list[str] = []
    for update in updates:
        local_ref, local_sha, remote_ref, _ = update
        target = _branch(remote_ref)
        if target not in (MAIN, DEVELOP):
            continue
        if local_sha == ZERO_SHA:
            errors.append(f"{target} can never be deleted from the remote.")
            continue
        if target == DEVELOP:
            if _non_ff(git, update):
                errors.append("develop only accepts fast-forward pushes; never rewrite its history.")
            continue
        errors.extend(_main_errors(git, remote, update, updates, audit))
        if _branch(local_ref).startswith(HOTFIX_PREFIX):
            notes.append(f"Hotfix {_branch(local_ref)} is going to main. Merge it straight back into develop next.")
    return errors, notes


# --- reminders ----------------------------------------------------------------------------------------


def hotfix_backmerge_reminder(git: Git, remote: str = "origin") -> str:
    """Non-empty while the current hotfix branch has commits develop does not."""
    branch = current_branch(git)
    if classify(branch) != "hotfix":
        return ""
    code, count = git(["rev-list", "--count", f"refs/remotes/{remote}/{DEVELOP}..HEAD"])
    if code != 0 or count in ("", "0"):
        return ""
    return (
        f"Butler: hotfix {branch} has {count} commit(s) not yet on develop. Hotfixes go to main and are "
        f"merged straight back into develop: `git switch develop && git merge {branch}`."
    )
