"""Integration: propose -> approve -> retrieve -> supersede -> retire against real SQLite."""

from pathlib import Path

import pytest

from butler_intelligence.application import Workspace
from butler_intelligence.application.approve_knowledge import approve, reject
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.application.retrieve_context import context_for, retrieve
from butler_intelligence.application.supersede_knowledge import history, propose_supersession, retire
from butler_intelligence.domain.candidate import CandidateStatus
from butler_intelligence.domain.evidence import Evidence, EvidenceKind
from butler_intelligence.domain.knowledge import KnowledgeKind, KnowledgeStatus
from butler_intelligence.governance import GovernanceError
from butler_intelligence.storage.database import open_database
from conftest import make_candidate

EVIDENCE = (Evidence(EvidenceKind.COMMIT, "abc123"),)


def test_candidates_are_never_retrieved_until_approved(ws: Workspace) -> None:
    cand = propose(ws, make_candidate())
    assert retrieve(ws, "chrome permissions") == []
    approve(ws, cand.id, "alex", "verified against chrome.md")
    hits = retrieve(ws, "which chrome permissions are allowed")
    assert [h.item.key for h in hits] == ["rule/mv3-permissions"]
    assert ws.candidates.get(cand.id).status is CandidateStatus.APPROVED


def test_duplicate_pending_proposals_are_deduplicated(ws: Workspace) -> None:
    a = propose(ws, make_candidate())
    b = propose(ws, make_candidate())
    assert a.id == b.id
    assert len(ws.candidates.list()) == 1


def test_propose_rejects_policy_violations_and_active_keys(ws: Workspace) -> None:
    with pytest.raises(GovernanceError, match="policy"):
        propose(ws, make_candidate(evidence=()))
    approve(ws, propose(ws, make_candidate()).id, "alex", "verified rule")
    with pytest.raises(GovernanceError, match="already has active"):
        propose(ws, make_candidate(body="A different body that is long enough to pass."))
    with pytest.raises(GovernanceError, match="must equal key"):
        propose(ws, make_candidate(key="rule/other", supersedes_key="rule/mv3-permissions"))


def test_supersession_keeps_exactly_one_active_version(ws: Workspace) -> None:
    approve(ws, propose(ws, make_candidate()).id, "alex", "initial rule")
    cand = propose_supersession(
        ws,
        "rule/mv3-permissions",
        "MV3 permissions v2",
        "Allow-list now also forbids optional broad host permissions entirely.",
        "agent:x",
        "s2",
        EVIDENCE,
    )
    v2 = approve(ws, cand.id, "alex", "updated policy")
    chain = history(ws, "rule/mv3-permissions")
    assert [(i.version, i.status) for i in chain] == [
        (1, KnowledgeStatus.SUPERSEDED),
        (2, KnowledgeStatus.ACTIVE),
    ]
    assert chain[0].superseded_by == v2.id and v2.supersedes == chain[0].id
    assert [h.item.version for h in retrieve(ws, "permissions")] == [2]


def test_supersede_and_retire_require_active_key(ws: Workspace) -> None:
    with pytest.raises(GovernanceError, match="No active"):
        propose_supersession(ws, "rule/none", "t", "a long enough body text", "agent:x", "s", EVIDENCE)
    with pytest.raises(GovernanceError, match="No active"):
        retire(ws, "rule/none", "alex", "cleanup")


def test_retire_removes_from_retrieval_and_needs_human(ws: Workspace) -> None:
    approve(ws, propose(ws, make_candidate()).id, "alex", "initial rule")
    with pytest.raises(GovernanceError, match="human"):
        retire(ws, "rule/mv3-permissions", "agent:bot", "obsolete")
    with pytest.raises(GovernanceError, match="rationale"):
        retire(ws, "rule/mv3-permissions", "alex", "")
    retire(ws, "rule/mv3-permissions", "alex", "obsolete now")
    assert retrieve(ws, "chrome permissions") == []


def test_reject_and_unknown_candidate(ws: Workspace) -> None:
    cand = propose(ws, make_candidate())
    decision = reject(ws, cand.id, "alex", "duplicate of docs")
    assert decision.reviewer == "alex"
    assert ws.candidates.list(CandidateStatus.REJECTED)[0].id == cand.id
    with pytest.raises(GovernanceError, match="Unknown"):
        approve(ws, "cand_missing", "alex", "whatever")


def test_approval_failure_rolls_back(ws: Workspace) -> None:
    cand = propose(ws, make_candidate())
    with pytest.raises(GovernanceError):
        approve(ws, cand.id, "agent:bot", "self approval")
    assert ws.candidates.get(cand.id).is_pending
    assert ws.knowledge.active() == []


def test_scope_and_context_rendering(ws: Workspace) -> None:
    approve(ws, propose(ws, make_candidate()).id, "alex", "chrome rule")
    approve(
        ws,
        propose(
            ws,
            make_candidate(
                key="rule/macos-tcc",
                kind=KnowledgeKind.RULE,
                title="Zero startup TCC prompts",
                body="Never request Accessibility or Screen Recording permissions at startup.",
                scope=("core/macos/",),
            ),
        ).id,
        "alex",
        "macos rule",
    )
    assert [h.item.key for h in retrieve(ws, "permissions", path="core/macos/App.swift")] == ["rule/macos-tcc"]
    ctx = context_for(ws, "permissions", path="core/chrome/src/a.ts")
    assert ctx.startswith("Butler engineering knowledge")
    assert "rule/mv3-permissions v1" in ctx
    assert len(context_for(ws, "permissions", max_chars=150)) <= 150
    queryless = retrieve(ws, "")
    assert {h.item.key for h in queryless} == {"rule/mv3-permissions", "rule/macos-tcc"}


def test_file_database_is_private_and_reopens(tmp_path: Path) -> None:
    path = tmp_path / "home" / "db.sqlite3"
    with open_database(path) as db:
        assert db.fts5_enabled in (True, False)
    assert oct(path.stat().st_mode & 0o777) == "0o600"
    assert oct(path.parent.stat().st_mode & 0o777) == "0o700"
    with open_database(path) as db:
        names = [r[0] for r in db.conn.execute("SELECT name FROM schema_migrations")]
        assert names[0] == "0001_initial.sql"
