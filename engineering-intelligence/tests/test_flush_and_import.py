"""The flush worker (working -> episodic -> reflective/candidate tiers) and the legacy SQLite import."""

from __future__ import annotations

import json
import sqlite3
from pathlib import Path

import pytest

from butler_intelligence.application import HookContext, Workspace
from butler_intelligence.application.capture_experience import capture_hook_event
from butler_intelligence.application.flush_journal import flush, memory_overview
from butler_intelligence.application.import_legacy import import_sqlite
from butler_intelligence.domain.candidate import CandidateStatus
from butler_intelligence.domain.knowledge import KnowledgeStatus
from butler_intelligence.storage.journal import SessionJournal
from butler_intelligence.storage.snapshot import load_snapshot

SESSION = "sess-flush"


def _journal_session(ws: Workspace, ended: bool) -> SessionJournal:
    journal = SessionJournal(ws.config.journal_dir)
    ctx = HookContext(config=ws.config, experiences=journal, clock=ws.clock)
    for status in ("failed", "passed"):
        capture_hook_event(
            ctx,
            {
                "hook_event_name": "PostToolUse",
                "session_id": SESSION,
                "tool_name": "Bash",
                "tool_input": {"command": "bun run test"},
                "tool_response": {"stdout": f"Tests  1 {status}"},
            },
        )
    if ended:
        capture_hook_event(ctx, {"hook_event_name": "SessionEnd", "session_id": SESSION, "reason": "exit"})
    return journal


def test_flush_moves_working_memory_and_reflects(ws: Workspace) -> None:
    journal = _journal_session(ws, ended=True)
    local = len(journal.for_session(SESSION))
    result = flush(ws, journal)
    assert result.sessions == 1 and result.inserted == local and result.reflected == 1
    assert result.journals_removed == 1 and journal.journals() == []
    assert len(ws.experiences.for_session(SESSION)) == local
    assert ws.reflections.latest(SESSION) is not None
    assert load_snapshot(ws.config.snapshot_path).ok
    again = flush(ws, journal)
    assert again.inserted == 0 and again.sessions == 0


def test_checkpoint_keeps_live_journal_and_is_idempotent(ws: Workspace) -> None:
    journal = _journal_session(ws, ended=False)
    first = flush(ws, journal, session_id=SESSION, checkpoint=True)
    assert first.reflected == 1 and first.journals_removed == 0
    assert ws.reflections.latest(SESSION).candidate_ids == ()
    assert flush(ws, journal, session_id=SESSION).inserted == 0
    overview = memory_overview(ws, journal)
    assert overview["tiers"]["working"] == {"journals": 1, "ended_unflushed": 0, "open_tasks": 0}
    assert sum(overview["tiers"]["episodic"].values()) == len(journal.for_session(SESSION))


def test_flush_prunes_expired_experiences(ws: Workspace, clock) -> None:
    journal = _journal_session(ws, ended=True)
    flush(ws, journal)
    clock.advance(days=31)
    assert flush(ws, journal).experiences_pruned > 0


LEGACY_DDL = """
CREATE TABLE experiences (id TEXT PRIMARY KEY, session_id TEXT, kind TEXT, summary TEXT, source TEXT,
  attributes TEXT, occurred_at TEXT);
CREATE TABLE candidates (id TEXT PRIMARY KEY, key TEXT, kind TEXT, title TEXT, body TEXT, scope TEXT,
  confidence REAL, evidence TEXT, proposed_by TEXT, source_session TEXT, supersedes_key TEXT, status TEXT,
  created_at TEXT);
CREATE TABLE knowledge (id TEXT PRIMARY KEY, key TEXT, version INTEGER, kind TEXT, title TEXT, body TEXT,
  scope TEXT, confidence REAL, evidence TEXT, provenance TEXT, status TEXT, supersedes TEXT, superseded_by TEXT,
  created_at TEXT);
CREATE TABLE approvals (id TEXT PRIMARY KEY, candidate_id TEXT, verdict TEXT, reviewer TEXT, rationale TEXT,
  decided_at TEXT);
CREATE TABLE reflections (id TEXT PRIMARY KEY, session_id TEXT, payload TEXT, created_at TEXT);
CREATE TABLE eval_reports (id TEXT PRIMARY KEY, dataset TEXT, k INTEGER, metrics TEXT, passed INTEGER,
  created_at TEXT);
"""
EV = json.dumps([{"kind": "commit", "ref": "abc", "note": ""}])
BODY = "Only request the allow-listed MV3 permissions; never tabs or cookies."


def _legacy_db(path: Path) -> Path:
    conn = sqlite3.connect(path)
    conn.executescript(LEGACY_DDL)
    ts = "2026-11-01T00:00:00+00:00"
    conn.execute("INSERT INTO experiences VALUES ('exp_1','s1','prompt','hi','hook','{\"a\":\"1\"}',?)", (ts,))
    for cid, status in (("cand_1", "approved"), ("cand_2", "approved"), ("cand_3", "pending")):
        conn.execute(
            "INSERT INTO candidates VALUES (?, 'rule/mv3', 'rule', 'MV3 permissions', ?, '[\"core/chrome/\"]',"
            " 0.8, ?, 'agent:x', 's1', ?, ?, ?)",
            (cid, BODY, EV, None if cid == "cand_1" else "rule/mv3", status, ts),
        )
    for aid, cid in (("appr_1", "cand_1"), ("appr_2", "cand_2")):
        conn.execute("INSERT INTO approvals VALUES (?, ?, 'approve', 'alex', 'verified', ?)", (aid, cid, ts))
    for kid, ver, status, sup, sup_by, cid in (
        ("kn_1", 1, "superseded", None, "kn_2", "cand_1"),
        ("kn_2", 2, "active", "kn_1", None, "cand_2"),
    ):
        prov = json.dumps(
            {
                "proposed_by": "agent:x",
                "approved_by": "alex",
                "source_session": "s1",
                "candidate_id": cid,
                "content_hash": "h",
            }
        )
        conn.execute(
            "INSERT INTO knowledge VALUES (?, 'rule/mv3', ?, 'rule', 'MV3 permissions', ?, '[\"core/chrome/\"]',"
            " 0.8, ?, ?, ?, ?, ?, ?)",
            (kid, ver, BODY, EV, prov, status, sup, sup_by, ts),
        )
    payload = json.dumps(
        {
            "experience_count": 1,
            "failure_count": 0,
            "tools_used": [["Bash", 1]],
            "files_touched": [],
            "highlights": ["x"],
            "candidate_ids": [],
        }
    )
    conn.execute("INSERT INTO reflections VALUES ('refl_1', 's1', ?, ?)", (payload, ts))
    conn.execute("INSERT INTO eval_reports VALUES ('eval_1', 'retrieval', 5, '{\"mrr\": 1.0}', 1, ?)", (ts,))
    conn.commit()
    conn.close()
    return path


def test_legacy_import_preserves_history_and_is_idempotent(ws: Workspace, tmp_path: Path) -> None:
    source = _legacy_db(tmp_path / "intelligence.sqlite3")
    counts = import_sqlite(ws, source)
    assert counts["candidates"] == 3 and counts["approvals"] == 2 and counts["knowledge"] == 2
    history = ws.knowledge.history("rule/mv3")
    assert [(k.version, k.status) for k in history] == [(1, KnowledgeStatus.SUPERSEDED), (2, KnowledgeStatus.ACTIVE)]
    assert ws.candidates.get("cand_2").status is CandidateStatus.APPROVED
    assert ws.candidates.get("cand_3").is_pending
    assert ws.evaluations.previous_metrics("retrieval") == {"mrr": 1.0}
    assert ws.reflections.latest("s1") is not None
    again = import_sqlite(ws, source)
    assert again.get("candidates", 0) == 0 and again.get("knowledge", 0) == 0 and again["experiences"] == 0


def test_legacy_import_rejects_missing_or_foreign_files(ws: Workspace, tmp_path: Path) -> None:
    with pytest.raises(FileNotFoundError):
        import_sqlite(ws, tmp_path / "absent.sqlite3")
    foreign = tmp_path / "other.sqlite3"
    sqlite3.connect(foreign).execute("CREATE TABLE notes (x)").connection.close()
    with pytest.raises(ValueError, match="not a butler-intelligence database"):
        import_sqlite(ws, foreign)
