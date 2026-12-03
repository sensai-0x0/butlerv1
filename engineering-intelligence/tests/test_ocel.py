"""Phase 6: episodes as an OCEL 2.0 object-centric event log (projection, Postgres views, standard export)."""

from __future__ import annotations

import sqlite3
from pathlib import Path

import pytest

from butler_intelligence.application import HookContext, Workspace
from butler_intelligence.application.capture_experience import capture_hook_event
from butler_intelligence.application.export_ocel import export_ocel
from butler_intelligence.application.flush_journal import flush
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.application.record_decision import decide
from butler_intelligence.application.track_task import start
from butler_intelligence.domain.evidence import Evidence, EvidenceKind
from butler_intelligence.domain.experience import Experience, ExperienceKind
from butler_intelligence.domain.ocel import ACTIVITIES, object_id
from butler_intelligence.storage.journal import SessionJournal
from conftest import T0, make_candidate

SESSION = "sess-ocel"


def _seed(ws: Workspace, clock) -> tuple[str, str]:
    hook = HookContext(config=ws.config, experiences=SessionJournal(ws.config.journal_dir), clock=clock)
    capture_hook_event(hook, {"hook_event_name": "SessionStart", "session_id": SESSION, "source": "startup"})
    capture_hook_event(
        hook,
        {
            "hook_event_name": "PostToolUse",
            "session_id": SESSION,
            "tool_name": "Edit",
            "tool_input": {"file_path": str(ws.config.project_root / "core/chrome/src/a.ts")},
            "tool_response": {},
        },
    )
    parent = start(hook, SESSION, "Ship Phase 6")
    child = start(hook, SESSION, "Write the exporter", parent_id=parent.id)
    decide(hook, SESSION, "Model files as objects", reason="process mining needs them")
    capture_hook_event(hook, {"hook_event_name": "SessionEnd", "session_id": SESSION, "reason": "exit"})
    flush(ws, SessionJournal(ws.config.journal_dir))
    failure = Experience(
        id="exp_fail",
        session_id=SESSION,
        kind=ExperienceKind.TOOL_FAILURE,
        summary="failed",
        source="hook",
        occurred_at=T0,
    )
    ws.experiences.add(failure)
    propose(ws, make_candidate(evidence=(Evidence(EvidenceKind.EXPERIENCE, "exp_fail"),)))
    return parent.id, child.id


def _read(path: Path) -> dict[str, list[tuple]]:
    conn = sqlite3.connect(path)
    try:
        names = [r[0] for r in conn.execute("SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name")]
        return {n: conn.execute(f'SELECT * FROM "{n}"').fetchall() for n in names}
    finally:
        conn.close()


def test_activity_names_and_object_ids_are_stable() -> None:
    assert ACTIVITIES[ExperienceKind.TOOL_USE] == ("Tool Use", "ToolUse")
    assert set(ACTIVITIES) == set(ExperienceKind)
    assert object_id("file", "a.ts") == object_id("file", "a.ts") != object_id("task", "a.ts")


def test_export_writes_a_standard_ocel_2_sqlite_file(ws: Workspace, clock, tmp_path: Path) -> None:
    parent, child = _seed(ws, clock)
    out = tmp_path / "log.ocel.sqlite"
    counts = export_ocel(ws, out)
    tables = _read(out)
    assert {"event", "object", "event_object", "object_object", "event_map_type", "object_map_type"} <= set(tables)
    assert "event_ToolUse" in tables and "object_File" in tables and "object_Task" in tables
    assert oct(out.stat().st_mode & 0o777) == "0o600"
    assert counts["event"] == len(tables["event"]) and counts["event"] >= 6
    qualifiers = {q for _, _, q in tables["event_object"]}
    assert {"in_session", "uses", "touches", "updates", "decides", "evidence_for"} <= qualifiers
    assert (object_id("task", child), object_id("task", parent), "subtask_of") in set(tables["object_object"])
    files = {label for (_, _, _, label) in tables["object_File"]}
    assert files == {"core/chrome/src/a.ts"}  # repo-relative, never an absolute path
    export_ocel(ws, out)  # re-export replaces the file cleanly
    assert len(_read(out)["event"]) == counts["event"]


@pytest.mark.postgres
def test_postgres_views_match_the_python_projection(pg_url: str, tmp_path: Path, clock) -> None:
    from butler_intelligence.application import open_workspace
    from butler_intelligence.config import load_config

    config = load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path), "BUTLER_INTEL_DATABASE_URL": pg_url})
    with open_workspace(config, clock=clock) as ws:
        _seed(ws, clock)
        out = tmp_path / "log.sqlite"
        export_ocel(ws, out)
        exported = {(e, o, q) for e, o, q in _read(out)["event_object"]}
        rows = ws.store.conn.execute(
            "SELECT event_id::text AS e, object_id::text AS o, qualifier AS q FROM butler_intel.ocel_event_objects"
        ).fetchall()
        assert {(r["e"], r["o"], r["q"]) for r in rows} == exported
        pairs = ws.store.conn.execute(
            "SELECT source_id::text AS s, target_id::text AS t, qualifier AS q FROM butler_intel.ocel_object_objects"
        ).fetchall()
        assert {(r["s"], r["t"], r["q"]) for r in pairs} == set(_read(out)["object_object"])
