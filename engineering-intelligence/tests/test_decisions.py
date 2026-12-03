"""Fast loop: structured decisions in the session journal, and what the session loop learns from them."""

from __future__ import annotations

import json
from pathlib import Path

import pytest

from butler_intelligence import cli
from butler_intelligence.application import HookContext, Workspace
from butler_intelligence.application.capture_experience import capture_hook_event
from butler_intelligence.application.flush_journal import flush
from butler_intelligence.application.record_decision import (
    DecisionError,
    acknowledge,
    current_session,
    decide,
    reverse,
    session_decisions,
    set_current_session,
)
from butler_intelligence.config import load_config
from butler_intelligence.domain.decision import MAX_DECISION_CHARS, DecisionStatus, fold_decisions
from butler_intelligence.domain.experience import ExperienceKind
from butler_intelligence.domain.knowledge import KnowledgeKind
from butler_intelligence.retrieval.decision_context import DECISION_HEADER, build_decision_context
from butler_intelligence.storage.journal import SessionJournal

SESSION = "sess-dec"
FAKE_AWS_KEY = "AKIA" + "ABCDEFGHIJKLMNOP"  # assembled at runtime so the repo's secret guard stays quiet


@pytest.fixture
def ctx(tmp_path: Path, clock) -> HookContext:
    config = load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path)})
    return HookContext(config=config, experiences=SessionJournal(config.journal_dir), clock=clock)


def test_decide_ack_and_reverse_append_records(ctx: HookContext, clock) -> None:
    first = decide(ctx, SESSION, "Use psycopg 3 for Postgres", reason="maintained, typed", alternatives=("asyncpg",))
    clock.advance(minutes=1)
    second = decide(ctx, SESSION, "Keep hooks stdlib-only", reason="no venv in hooks", durable=True)
    acknowledge(ctx, SESSION, first.id)
    reverse(ctx, SESSION, second.id, reason="hooks now run under uv")
    records = ctx.experiences.for_session(SESSION)
    assert [e.kind for e in records] == [ExperienceKind.DECISION] * 4  # nothing is edited in place
    by_id = {d.id: d for d in session_decisions(ctx.experiences, SESSION)}
    assert by_id[first.id].status is DecisionStatus.ACKNOWLEDGED
    assert by_id[first.id].alternatives == ("asyncpg",)
    assert by_id[second.id].status is DecisionStatus.REVERSED
    assert by_id[second.id].durable and by_id[second.id].reversal_reason == "hooks now run under uv"


def test_decisions_are_validated(ctx: HookContext) -> None:
    with pytest.raises(DecisionError, match="required"):
        decide(ctx, SESSION, "   ")
    with pytest.raises(DecisionError, match=str(MAX_DECISION_CHARS)):
        decide(ctx, SESSION, "x" * (MAX_DECISION_CHARS + 1))
    with pytest.raises(DecisionError, match="secret"):
        decide(ctx, SESSION, f"Use key {FAKE_AWS_KEY} for deploys")
    made = decide(ctx, SESSION, "Ship behind a flag")
    with pytest.raises(DecisionError, match="unknown decision"):
        acknowledge(ctx, SESSION, "dec_missing")
    with pytest.raises(DecisionError, match="reason"):
        reverse(ctx, SESSION, made.id, reason="no")
    reverse(ctx, SESSION, made.id, reason="flag system not ready")
    with pytest.raises(DecisionError, match="already reversed"):
        reverse(ctx, SESSION, made.id, reason="twice is a mistake")


def test_text_is_redacted_before_it_is_journalled(ctx: HookContext) -> None:
    decide(ctx, SESSION, "Mirror /Users/alex/notes into the fixture", reason="ask alex@example.com first")
    raw = ctx.config.journal_dir.joinpath(f"{SESSION}.jsonl").read_text()
    assert "/Users/alex" not in raw and "alex@example.com" not in raw


def test_fold_ignores_other_sessions_and_orphan_updates(ctx: HookContext) -> None:
    made = decide(ctx, SESSION, "Adopt BM25 ranking")
    other = decide(ctx, "another-session", "Unrelated")
    acknowledge(ctx, "another-session", other.id)
    decisions = fold_decisions(ctx.experiences.for_session(SESSION))
    assert [d.id for d in decisions] == [made.id]


def test_decision_context_block(ctx: HookContext) -> None:
    assert build_decision_context([], 500) == ""
    kept = decide(ctx, SESSION, "Use psycopg 3", reason="typed")
    dropped = decide(ctx, SESSION, "Vendor a driver into hooks")
    reverse(ctx, SESSION, dropped.id, reason="breaks stdlib-only hooks")
    block = build_decision_context(session_decisions(ctx.experiences, SESSION), 500)
    assert block.startswith(DECISION_HEADER)
    assert f"[active] Use psycopg 3 ({kept.id})" in block
    assert "[reversed] Vendor a driver into hooks — breaks stdlib-only hooks" in block
    assert len(build_decision_context(session_decisions(ctx.experiences, SESSION), 120)) <= 120


def test_current_session_marker(ctx: HookContext) -> None:
    assert current_session(ctx.config) == "cli"
    set_current_session(ctx.config, "sess-live")
    assert current_session(ctx.config) == "sess-live"
    assert oct(ctx.config.home.joinpath("current-session").stat().st_mode & 0o777) == "0o600"
    ctx.config.home.joinpath("current-session").write_text("../../escape")
    assert current_session(ctx.config) == "cli"  # an unsafe marker is ignored, not trusted


def test_session_loop_learns_from_reversed_and_durable_decisions(ws: Workspace) -> None:
    journal = SessionJournal(ws.config.journal_dir)
    hook = HookContext(config=ws.config, experiences=journal, clock=ws.clock)
    reversed_one = decide(hook, SESSION, "Store snapshots as YAML")
    reverse(hook, SESSION, reversed_one.id, reason="JSON is stdlib and digest-friendly")
    decide(hook, SESSION, "Experiences expire after 30 days", reason="privacy bound", durable=True)
    decide(hook, SESSION, "Rename a local variable")  # not durable: never becomes a candidate
    capture_hook_event(hook, {"hook_event_name": "SessionEnd", "session_id": SESSION, "reason": "exit"})
    flush(ws, journal)
    pending = {c.key: c for c in ws.candidates.list()}
    pitfall = pending["pitfall/reversed-store-snapshots-as-yaml"]
    assert pitfall.kind is KnowledgeKind.PITFALL and "JSON is stdlib" in pitfall.body
    assert len(pitfall.evidence) == 2
    durable = pending["decision/experiences-expire-after-30-days"]
    assert durable.kind is KnowledgeKind.DECISION and "privacy bound" in durable.body
    assert not any("rename-a-local-variable" in k for k in pending)
    highlights = ws.reflections.latest(SESSION).highlights
    assert "decisions: 3 made, 0 acknowledged, 1 reversed" in highlights


def test_decide_cli_runs_without_a_database(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("CLAUDE_PROJECT_DIR", str(tmp_path))
    monkeypatch.setenv("BUTLER_INTEL_HOME", str(tmp_path / "intel"))
    monkeypatch.delenv("BUTLER_INTEL_DATABASE_URL", raising=False)
    assert cli.main(["--json", "decide", "Use bun only", "--reason", "repo rule", "--alt", "npm"]) == 0
    made = json.loads(capsys.readouterr().out)
    assert made["status"] == "active" and made["session"] == "cli"
    assert cli.main(["--json", "decide", "--ack", made["id"]]) == 0
    capsys.readouterr()
    assert cli.main(["--json", "decide", "--reverse", made["id"]]) == cli.EXIT_ERROR  # needs --reason
    assert "reason" in capsys.readouterr().err
    assert cli.main(["--json", "decisions"]) == 0
    listed = json.loads(capsys.readouterr().out)
    assert listed[0]["status"] == "acknowledged" and listed[0]["alternatives"] == ["npm"]
    assert cli.main(["decide"]) == cli.EXIT_ERROR  # no text and no --ack/--reverse


def test_task_cli_runs_without_a_database(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    monkeypatch.setenv("CLAUDE_PROJECT_DIR", str(tmp_path))
    monkeypatch.setenv("BUTLER_INTEL_HOME", str(tmp_path / "intel"))
    monkeypatch.delenv("BUTLER_INTEL_DATABASE_URL", raising=False)
    assert cli.main(["--json", "task", "start", "Write Phase 5 docs", "--owner", "agent:docs"]) == 0
    task_id = json.loads(capsys.readouterr().out)["id"]
    assert cli.main(["--json", "task", "block", task_id, "--reason", "Waiting for review"]) == 0
    assert json.loads(capsys.readouterr().out)["status"] == "blocked"
    assert cli.main(["--json", "task", "checkpoint", task_id, "--note", "Outline done"]) == 0
    capsys.readouterr()
    assert cli.main(["--json", "task", "resume", task_id]) == 0
    assert cli.main(["--json", "task", "done", task_id]) == 0
    capsys.readouterr()
    assert cli.main(["--json", "tasks"]) == 0
    [listed] = json.loads(capsys.readouterr().out)
    assert listed["status"] == "done" and listed["checkpoint"] == "Outline done"
    assert cli.main(["--json", "task", "resume", task_id]) == cli.EXIT_ERROR  # done is final
    assert "cannot move" in capsys.readouterr().err
