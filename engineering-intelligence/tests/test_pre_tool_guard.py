"""PreToolUse guard: knowledge decisions need a human click; the store is written only via butler-intel."""

from __future__ import annotations

import importlib.util
import sys
from pathlib import Path
from types import ModuleType

import pytest

HOOKS = Path(__file__).resolve().parents[2] / ".claude" / "hooks"
FORCE_PUSH_MAIN = "git push --" + "force origin main"


def _load_guard() -> ModuleType:
    sys.path.insert(0, str(HOOKS))
    spec = importlib.util.spec_from_file_location("pre_tool_guard_under_test", HOOKS / "pre_tool_guard.py")
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


guard = _load_guard()


@pytest.fixture(autouse=True)
def store_env(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    # The guard resolves relative write paths against the cwd. Run inside the throwaway project so
    # these rule tests do not inherit the branch policy from the developer's real checkout (the
    # branch policy has its own tests in test_branch_policy.py).
    monkeypatch.chdir(tmp_path)
    monkeypatch.setenv("CLAUDE_PROJECT_DIR", str(tmp_path))
    monkeypatch.delenv("BUTLER_INTEL_HOME", raising=False)
    monkeypatch.delenv("BUTLER_INTEL_DATABASE_URL", raising=False)


def decision(command: str) -> str | None:
    verdict = guard.check_command(command)
    return None if verdict is None else verdict[0]


# --- knowledge decisions: the human accepts each one -------------------------------------


@pytest.mark.parametrize(
    "command",
    [
        "butler-intel approve cand-123 --rationale ok",
        "uv run butler-intel reject cand-123 --rationale dup",
        "butler-intel --json retire rule/bridge-socket --rationale moved",
        "uv run --project engineering-intelligence butler-intel approve cand-1 --rationale x",
        "PYTHONPATH=engineering-intelligence/src python3 -m butler_intelligence approve cand-1 --rationale x",
        "python3 -m butler_intelligence retire rule/x --rationale y",
        "python3 -c 'from butler_intelligence.application.approve_knowledge import approve'",
    ],
)
def test_knowledge_decisions_need_a_human_click(command: str) -> None:
    verdict = guard.check_command(command)
    assert verdict is not None
    kind, reason = verdict
    assert kind == "ask"
    assert "human" in reason.lower()


@pytest.mark.parametrize(
    "command",
    [
        "butler-intel candidates --status pending",
        "butler-intel propose --key rule/x --kind rule --title t --body b --evidence doc:x",
        'butler-intel retrieve "how do we approve bridge changes"',
        "butler-intel knowledge --key rule/x",
        "ls .butler-intelligence/journal",
        "psql -d postgres -c 'select 1'",
        "sqlite3 /tmp/scratch.db .tables",
        "swift test",
    ],
)
def test_ordinary_commands_pass(command: str) -> None:
    assert decision(command) is None


# --- the store is written only through butler-intel --------------------------------------


@pytest.mark.parametrize(
    "command",
    [
        'psql "$BUTLER_INTEL_DATABASE_URL" -c "UPDATE butler_intel.knowledge SET status = \'active\'"',
        "psql -d butler -c 'DELETE FROM butler_intel.approvals'",
        "python3 -c \"import os, psycopg; psycopg.connect(os.environ['BUTLER_INTEL_DATABASE_URL'])\"",
        "sqlite3 .butler-intelligence/intelligence.sqlite3 .dump",
        "echo '{}' > .butler-intelligence/knowledge-snapshot.json",
        "rm -rf .butler-intelligence/journal",
        "sed -i '' s/x/y/ .butler-intelligence/knowledge-snapshot.json",
    ],
)
def test_direct_store_access_is_denied(command: str) -> None:
    assert decision(command) == "deny"


def test_the_configured_store_is_recognised(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    url = "postgresql://alex@/butler?host=/tmp/pgsock"
    home = tmp_path / "custom-home"
    monkeypatch.setenv("BUTLER_INTEL_DATABASE_URL", url)
    monkeypatch.setenv("BUTLER_INTEL_HOME", str(home))
    assert decision(f"psql '{url}' -c 'select 1'") == "deny"
    assert decision(f"cp evil.json {home}/knowledge-snapshot.json") == "deny"
    verdict = guard.check_write({"file_path": str(home / "journal" / "s.jsonl"), "content": "{}"}, "Write")
    assert verdict is not None and verdict[0] == "deny"


@pytest.mark.parametrize(
    "path",
    [
        ".butler-intelligence/knowledge-snapshot.json",
        "/Users/x/repo/.butler-intelligence/journal/session.jsonl",
        "/Users/x/repo/.butler-intelligence/intelligence.sqlite3-wal",
    ],
)
def test_store_files_cannot_be_written(path: str) -> None:
    verdict = guard.check_write({"file_path": path, "content": "x"}, "Write")
    assert verdict is not None and verdict[0] == "deny"


def test_existing_rules_still_apply() -> None:
    assert decision(FORCE_PUSH_MAIN) == "deny"
    assert decision("npm install left-pad") == "deny"
    assert guard.check_write({"file_path": "core/x.ts", "content": "const a = 1"}, "Write") is None


@pytest.mark.parametrize(
    "path",
    [".env.example", ".env.development.example", "config/.env.staging.template", "/repo/.env.sample"],
)
def test_env_templates_may_be_written(path: str) -> None:
    assert guard.check_write({"file_path": path, "content": "ANTHROPIC_API_KEY="}, "Write") is None


@pytest.mark.parametrize(
    "path", [".env", ".env.development", "/repo/.env.production", ".env.example.bak", ".env.dev.example.local"]
)
def test_real_env_files_are_denied(path: str) -> None:
    verdict = guard.check_write({"file_path": path, "content": "X=1"}, "Write")
    assert verdict is not None and verdict[0] == "deny"
