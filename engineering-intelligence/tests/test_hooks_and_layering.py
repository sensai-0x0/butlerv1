"""Hooks run stdlib-only and offline: they journal, read the snapshot, and never import a DB driver."""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

import pytest

from butler_intelligence.domain.knowledge import KnowledgeItem, KnowledgeKind, Provenance
from butler_intelligence.storage.journal import SessionJournal
from butler_intelligence.storage.snapshot import write_snapshot
from conftest import T0

REPO_ROOT = Path(__file__).resolve().parents[2]
SRC = REPO_ROOT / "engineering-intelligence" / "src"
HOOKS = REPO_ROOT / ".claude" / "hooks"
HOOK_MODULES = (
    "butler_intelligence.application.capture_experience",
    "butler_intelligence.application.retrieve_context",
    "butler_intelligence.storage.journal",
    "butler_intelligence.storage.snapshot",
    "butler_intelligence.governance.policy",
    "butler_intelligence.ingestion.redaction",
    "butler_intelligence.application.record_decision",
    "butler_intelligence.retrieval.decision_context",
    "butler_intelligence.application.track_task",
    "butler_intelligence.retrieval.task_context",
)


def test_hook_facing_modules_never_import_a_database_driver() -> None:
    code = (
        f"import sys; sys.path.insert(0, {str(SRC)!r}); "
        + "; ".join(f"import {m}" for m in HOOK_MODULES)
        + "; bad = [m for m in sys.modules if m.split('.')[0] in ('psycopg', 'psycopg_binary', 'sqlite3')];"
        " print(','.join(bad)); sys.exit(1 if bad else 0)"
    )
    # -I and -S: no user site, no site-packages, exactly what a bare `python3` hook process can import.
    out = subprocess.run([sys.executable, "-I", "-S", "-c", code], capture_output=True, text=True, check=False)
    assert out.returncode == 0, f"hook modules imported: {out.stdout} {out.stderr}"


@pytest.fixture
def hook_env(tmp_path: Path) -> dict[str, str]:
    env = {k: v for k, v in os.environ.items() if not k.startswith("BUTLER_")}
    env.update({"CLAUDE_PROJECT_DIR": str(REPO_ROOT), "BUTLER_INTEL_HOME": str(tmp_path / "intel")})
    return env


def _run_hook(name: str, payload: dict, env: dict[str, str]) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, "-S", str(HOOKS / name)],
        input=json.dumps(payload),
        capture_output=True,
        text=True,
        env=env,
        check=False,
        timeout=30,
    )


def _seed_snapshot(home: Path) -> None:
    item = KnowledgeItem(
        key="rule/bun-only",
        version=1,
        kind=KnowledgeKind.RULE,
        title="Use bun only",
        body="Never use npm, yarn or pnpm in this repository; bun is the package manager.",
        scope=(),
        confidence=0.9,
        evidence=(),
        provenance=Provenance("agent:x", "alex", "s", "c", "h"),
        created_at=T0,
    )
    write_snapshot(home / "knowledge-snapshot.json", [item], pending_candidates=2, generated_at=T0)


def test_hooks_capture_to_journal_and_inject_snapshot_knowledge(hook_env: dict[str, str], tmp_path: Path) -> None:
    home = tmp_path / "intel"
    _seed_snapshot(home)
    session = {"session_id": "sess-hook", "cwd": str(REPO_ROOT)}

    start = _run_hook("session_start.py", {**session, "hook_event_name": "SessionStart", "source": "startup"}, hook_env)
    assert start.returncode == 0
    start_ctx = json.loads(start.stdout)["hookSpecificOutput"]["additionalContext"]
    assert "rule/bun-only" in start_ctx and "2 knowledge candidate(s) await human review" in start_ctx
    assert "flush skipped" in start.stderr  # no database configured: journal kept, nothing lost

    prompt = _run_hook(
        "prompt_context.py",
        {**session, "hook_event_name": "UserPromptSubmit", "prompt": "should I use npm or bun here?"},
        hook_env,
    )
    assert "rule/bun-only" in json.loads(prompt.stdout)["hookSpecificOutput"]["additionalContext"]

    edit = {
        **session,
        "hook_event_name": "PostToolUse",
        "tool_name": "Edit",
        "tool_input": {"file_path": str(REPO_ROOT / "engineering-intelligence/src/x.py")},
        "tool_response": {},
    }
    assert _run_hook("post_tool_capture.py", edit, hook_env).returncode == 0
    stop = _run_hook("stop_check.py", {**session, "hook_event_name": "Stop"}, hook_env)
    assert "engineering-intelligence/" in json.loads(stop.stdout)["systemMessage"]

    end = _run_hook("session_end.py", {**session, "hook_event_name": "SessionEnd", "reason": "exit"}, hook_env)
    assert end.returncode == 0
    infos = SessionJournal(home / "journal").journals()
    assert [(i.session_id, i.ended) for i in infos] == [("sess-hook", True)]
    kinds = [e.kind.value for e in SessionJournal(home / "journal").for_session("sess-hook")]
    assert kinds[0] == "session_start" and kinds[-1] == "session_end" and "tool_use" in kinds


def test_hooks_fail_open_and_respect_kill_switch(hook_env: dict[str, str], tmp_path: Path) -> None:
    broken = _run_hook(
        "prompt_context.py", {"hook_event_name": "UserPromptSubmit", "session_id": "s", "prompt": "anything"}, hook_env
    )
    assert broken.returncode == 0 and broken.stdout == ""  # no snapshot: no context, no crash
    off = _run_hook(
        "post_tool_capture.py",
        {"hook_event_name": "PostToolUse", "session_id": "s", "tool_name": "Bash", "tool_input": {"command": "ls"}},
        {**hook_env, "BUTLER_INTEL_DISABLED": "1"},
    )
    assert off.returncode == 0
    kinds = [e.kind.value for e in SessionJournal(tmp_path / "intel" / "journal").for_session("s")]
    assert kinds == ["prompt"]  # the prompt was journalled; the tool call under the kill switch was not


def _decide(env: dict[str, str], *args: str) -> subprocess.CompletedProcess[str]:
    """`decide` through a bare interpreter with no site-packages: the fast loop needs no driver."""
    return subprocess.run(
        [sys.executable, "-S", "-m", "butler_intelligence", "--json", *args],
        capture_output=True,
        text=True,
        env={**env, "PYTHONPATH": str(SRC)},
        check=False,
        timeout=30,
    )


def test_fast_loop_round_trip_through_hooks(hook_env: dict[str, str], tmp_path: Path) -> None:
    session = {"session_id": "sess-fast", "cwd": str(REPO_ROOT)}
    _run_hook("session_start.py", {**session, "hook_event_name": "SessionStart", "source": "startup"}, hook_env)
    assert (tmp_path / "intel" / "current-session").read_text() == "sess-fast"

    made = _decide(hook_env, "decide", "Keep hooks stdlib-only", "--reason", "no venv in hooks", "--durable")
    assert made.returncode == 0, made.stderr
    decision = json.loads(made.stdout)
    assert decision["session"] == "sess-fast" and decision["durable"] is True

    prompt = _run_hook(
        "prompt_context.py", {**session, "hook_event_name": "UserPromptSubmit", "prompt": "next step?"}, hook_env
    )
    injected = json.loads(prompt.stdout)["hookSpecificOutput"]["additionalContext"]
    assert "Decisions this session" in injected and f"Keep hooks stdlib-only ({decision['id']})" in injected

    assert _decide(hook_env, "decide", "--reverse", decision["id"], "--reason", "superseded").returncode == 0
    prompt = _run_hook(
        "prompt_context.py", {**session, "hook_event_name": "UserPromptSubmit", "prompt": "and now?"}, hook_env
    )
    injected = json.loads(prompt.stdout)["hookSpecificOutput"]["additionalContext"]
    assert "[reversed] Keep hooks stdlib-only — superseded" in injected


def test_session_start_offers_to_resume_unfinished_tasks(hook_env: dict[str, str], tmp_path: Path) -> None:
    from butler_intelligence.domain.task import Task, TaskStatus

    home = tmp_path / "intel"
    task = Task(title="Finish Phase 5", session_id="old", status=TaskStatus.INTERRUPTED, checkpoint="CLI left")
    write_snapshot(home / "knowledge-snapshot.json", [], pending_candidates=0, generated_at=T0, open_tasks=[task])
    start = _run_hook("session_start.py", {"hook_event_name": "SessionStart", "session_id": "new"}, hook_env)
    injected = json.loads(start.stdout)["hookSpecificOutput"]["additionalContext"]
    assert "Unfinished tasks" in injected and f"[interrupted] Finish Phase 5 ({task.id}) — CLI left" in injected


def test_stop_check_reminds_to_consolidate_after_a_milestone_edit(hook_env: dict[str, str]) -> None:
    session = {"session_id": "sess-ms", "cwd": str(REPO_ROOT)}
    edit = {
        **session,
        "hook_event_name": "PostToolUse",
        "tool_name": "Edit",
        "tool_input": {"file_path": str(REPO_ROOT / "plans/MILESTONES.md")},
        "tool_response": {},
    }
    _run_hook("post_tool_capture.py", edit, hook_env)
    stop = _run_hook("stop_check.py", {**session, "hook_event_name": "Stop"}, hook_env)
    assert "butler-intel consolidate --phase" in json.loads(stop.stdout)["systemMessage"]
