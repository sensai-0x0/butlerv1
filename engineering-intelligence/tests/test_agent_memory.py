"""Phase 10: agent-specific memory — retrieved only by its specialist, never the only home of a rule."""

from __future__ import annotations

import pytest

from butler_intelligence.application import Workspace
from butler_intelligence.application.approve_knowledge import approve
from butler_intelligence.application.flush_journal import export_snapshot
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.application.retrieve_context import context_from_snapshot, retrieve
from butler_intelligence.application.supersede_knowledge import propose_supersession
from butler_intelligence.domain.evidence import Evidence, EvidenceKind
from butler_intelligence.domain.knowledge import KnowledgeKind
from butler_intelligence.governance import GovernanceError
from butler_intelligence.storage.snapshot import load_snapshot
from conftest import T0, make_candidate


def _swift_pitfall(**overrides: object):
    fields: dict[str, object] = {
        "key": "pitfall/swiftpm-cache",
        "kind": KnowledgeKind.PITFALL,
        "title": "SwiftPM cache goes stale after switching branches",
        "body": "Run swift package clean when SwiftPM reports missing generated tokens after a branch switch.",
        "agent": "macos-engineer",
        "scope": ("core/macos/",),
    }
    fields.update(overrides)
    return make_candidate(**fields)


def test_agent_memory_is_retrieved_only_by_its_agent(ws: Workspace) -> None:
    item = approve(ws, propose(ws, _swift_pitfall()).id, "alex", "seen twice")
    assert item.agent == "macos-engineer"
    query = "swiftpm stale generated tokens"
    assert retrieve(ws, query) == []  # the main session does not see specialist memory
    assert [s.item.key for s in retrieve(ws, query, agent="macos-engineer")] == [item.key]
    assert retrieve(ws, query, agent="chrome-engineer") == []


def test_shared_memory_is_retrieved_by_every_agent(ws: Workspace) -> None:
    shared = approve(ws, propose(ws, _swift_pitfall(agent=None, key="pitfall/swiftpm-shared")).id, "alex", "shared")
    assert [s.item.key for s in retrieve(ws, "swiftpm stale", agent="macos-engineer")] == [shared.key]


def test_rules_and_decisions_must_be_shared(ws: Workspace) -> None:
    for kind in (KnowledgeKind.RULE, KnowledgeKind.DECISION):
        with pytest.raises(GovernanceError, match="shared"):
            propose(ws, _swift_pitfall(kind=kind, key=f"{kind.value}/agent-only"))
    with pytest.raises(GovernanceError, match="agent"):
        propose(ws, _swift_pitfall(agent="Not An Agent!"))


def test_supersession_keeps_the_agent_and_snapshot_round_trips(ws: Workspace) -> None:
    item = approve(ws, propose(ws, _swift_pitfall()).id, "alex", "seen twice")
    revision = propose_supersession(
        ws,
        item.key,
        "SwiftPM cache goes stale",
        "Run swift package reset when generated tokens go missing after a switch.",
        "agent:macos-engineer",
        "s2",
        (Evidence(EvidenceKind.COMMIT, "abc"),),
    )
    assert revision.agent == "macos-engineer"
    export_snapshot(ws)
    snap = load_snapshot(ws.config.snapshot_path)
    assert snap.ok and snap.items[0].agent == "macos-engineer"
    assert context_from_snapshot(snap, ws.config, "swiftpm stale generated tokens", T0) == ""  # hooks: main session


@pytest.mark.postgres
def test_database_refuses_agent_only_norms(pg_url: str, tmp_path, clock) -> None:
    import psycopg

    from butler_intelligence.application import open_workspace
    from butler_intelligence.config import load_config

    config = load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path), "BUTLER_INTEL_DATABASE_URL": pg_url})
    with open_workspace(config, clock=clock) as ws:
        approve(ws, propose(ws, make_candidate()).id, "alex", "shared rule")
        with pytest.raises(psycopg.errors.CheckViolation):
            ws.store.conn.execute("UPDATE butler_intel.norms SET agent = 'macos-engineer'")
