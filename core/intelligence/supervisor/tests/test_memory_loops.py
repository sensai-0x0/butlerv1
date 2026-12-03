"""The fast, session and phase loops over the Supervisor's own records. Deterministic; no model calls."""

from __future__ import annotations

from sqlalchemy import text

import factories as f
from butler_supervisor.domain.lifecycle import MemoryLifecycle
from butler_supervisor.domain.links import NodeType
from butler_supervisor.domain.loops import DAY_US
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.domain.reflections import Finding, Reflection
from butler_supervisor.maintenance.fast import HYPOTHESIS_TTL_US, hypothesis_id, run_fast
from butler_supervisor.maintenance.maintain import LoopContext, maintain
from butler_supervisor.maintenance.phase import proposal_id, run_phase
from butler_supervisor.maintenance.session import run_session
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.records import RecordStore

L = MemoryLifecycle
HYP = hypothesis_id("find-1")


def _ctx(store: Store, clock, since: int | None = None) -> LoopContext:
    return LoopContext(store=store, clock=clock, now_us=clock(), run_id="loop-test", records=RecordStore(store, clock),
                       links=MemoryLinks(store, clock), since_us=since)


def _finding(store: Store, clock, finding_id: str = "find-1", **overrides: object) -> None:
    body = f.finding() | {"finding_id": finding_id} | overrides
    RecordStore(store, clock).save(Finding.model_validate(body))


def _memory(store: Store, memory_id: str = HYP) -> SupervisorMemoryRecord | None:
    return RecordStore(store).latest(SupervisorMemoryRecord, memory_id)


def _relations(store: Store, node_type: NodeType, node_id: str) -> set[tuple[str, str, str]]:
    return {(x.relation.value, x.source_id, x.target_id) for x in MemoryLinks(store).touching(node_type, node_id)}


# --- fast ---------------------------------------------------------------------------------------------------


def test_fast_turns_a_finding_into_linked_hypothesis_memory_once(store: Store, clock) -> None:
    _finding(store, clock)
    counts = run_fast(_ctx(store, clock))
    memory = _memory(store)
    assert counts["created"] == 1 and memory is not None
    assert memory.memory_type.value == "hypothesis" and memory.effective_lifecycle is L.SUPPORTED  # substantiated
    assert memory.source_record.record_id == "find-1" and memory.title == f.finding()["title"]
    assert _relations(store, NodeType.MEMORY, HYP) == {
        ("derived_from", HYP, "find-1"), ("evidence_for", "ev-1", HYP)}
    again = run_fast(_ctx(store, clock))
    assert again["created"] == 0 and again["unchanged"] == 1
    assert len(RecordStore(store).history(SupervisorMemoryRecord, HYP)) == 1


def test_fast_follows_the_finding_lifecycle_as_new_revisions(store: Store, clock) -> None:
    _finding(store, clock, status="identified")
    run_fast(_ctx(store, clock))
    assert _memory(store).effective_lifecycle is L.OPEN
    _finding(store, clock, status="disputed")
    assert run_fast(_ctx(store, clock))["moved"] == 1
    assert _memory(store).effective_lifecycle is L.REFUTED
    assert ("evidence_against", "find-1", HYP) in _relations(store, NodeType.MEMORY, HYP)
    lifecycles = [m.effective_lifecycle for m in RecordStore(store).history(SupervisorMemoryRecord, HYP)]
    assert lifecycles == [L.OPEN, L.REFUTED]  # history is kept; nothing is edited


def test_resolved_is_left_for_a_proposal_and_a_recurrence_reopens(store: Store, clock) -> None:
    _finding(store, clock)
    run_fast(_ctx(store, clock))
    _finding(store, clock, status="resolved")
    assert run_fast(_ctx(store, clock))["unchanged"] == 1 and _memory(store).effective_lifecycle is L.SUPPORTED
    _finding(store, clock, status="investigating")
    run_fast(_ctx(store, clock))
    assert _memory(store).effective_lifecycle is L.INVESTIGATING


def test_resolved_and_superseded_findings_never_create_memory(store: Store, clock) -> None:
    _finding(store, clock, "find-r", status="resolved")
    _finding(store, clock, "find-s", status="superseded")
    assert run_fast(_ctx(store, clock))["created"] == 0


def test_promoted_memory_is_never_moved_by_a_loop(store: Store, clock) -> None:
    _finding(store, clock)
    run_fast(_ctx(store, clock))
    promoted = _memory(store).model_copy(update={"lifecycle": L.PROMOTED})
    RecordStore(store, clock).save(promoted)
    _finding(store, clock, status="disputed")
    assert run_fast(_ctx(store, clock))["blocked"] == 1
    assert _memory(store).effective_lifecycle is L.PROMOTED  # only an approved proposal may change it


# --- session ------------------------------------------------------------------------------------------------


def test_session_links_each_new_reflection_to_its_memory(store: Store, clock) -> None:
    _finding(store, clock)
    run_fast(_ctx(store, clock))
    records = RecordStore(store, clock)
    records.save(Reflection.model_validate(f.reflection()))
    episodic = SupervisorMemoryRecord.model_validate(f.memory_record(
        memory_id="mem-ep-1", memory_type="episodic", epistemic_status="observed",
        source_record={"record_type": "reflection", "record_id": "refl-1"}))
    records.save(episodic)
    counts = run_session(_ctx(store, clock))
    assert counts == {"sessions": 1, "linked": 2}
    assert ("evidence_for", "refl-1", HYP) in _relations(store, NodeType.MEMORY, HYP)
    assert ("derived_from", "mem-ep-1", "refl-1") in _relations(store, NodeType.MEMORY, "mem-ep-1")
    assert run_session(_ctx(store, clock, since=clock()))["sessions"] == 0  # already handled


# --- phase --------------------------------------------------------------------------------------------------


def test_phase_drafts_a_promotion_for_supported_memory_once(store: Store, clock) -> None:
    _finding(store, clock)
    run_fast(_ctx(store, clock))
    counts = run_phase(_ctx(store, clock))
    assert counts["proposed"] == 1
    proposal = RecordStore(store).latest(ImprovementProposal, proposal_id("memory_promotion", HYP, 1))
    assert proposal is not None and proposal.proposal_type == "memory_promotion"
    assert proposal.approval_class == "memory.lifecycle" and proposal.status == "awaiting_approval"
    assert proposal.supporting_findings == ("find-1",)
    assert ("proposes", proposal.proposal_id, HYP) in _relations(store, NodeType.MEMORY, HYP)
    assert _memory(store).effective_lifecycle is L.SUPPORTED  # proposing changes nothing by itself
    assert run_phase(_ctx(store, clock))["proposed"] == 0


def test_phase_drafts_go_through_the_shared_state_machine(store: Store, clock) -> None:
    _finding(store, clock)
    run_fast(_ctx(store, clock))
    run_phase(_ctx(store, clock))
    history = RecordStore(store).history(ImprovementProposal, proposal_id("memory_promotion", HYP, 1))
    assert [p.status for p in history] == ["proposed", "awaiting_approval"]  # proposals.TRANSITIONS, actor supervisor
    with store.engine.connect() as connection:
        actions = [r[0] for r in connection.execute(text(
            "SELECT action FROM audit_events WHERE target_type = 'improvement_proposals' ORDER BY sequence"))]
    assert actions == ["improvement_proposals.created", "improvement_proposals.revised"]


def test_phase_proposes_retirement_when_the_finding_is_resolved(store: Store, clock) -> None:
    _finding(store, clock, status="identified")
    run_fast(_ctx(store, clock))
    _finding(store, clock, status="resolved")
    run_phase(_ctx(store, clock))
    retirement = RecordStore(store).latest(ImprovementProposal, proposal_id("memory_retirement", HYP, 1))
    assert retirement is not None and retirement.proposed_changes[0].value == "retired"


def test_phase_expires_overdue_hypotheses(store: Store, clock) -> None:
    _finding(store, clock, status="identified")
    run_fast(_ctx(store, clock))
    clock.now += HYPOTHESIS_TTL_US + DAY_US
    assert run_phase(_ctx(store, clock))["expired"] == 1
    assert _memory(store).effective_lifecycle is L.EXPIRED


def test_phase_links_duplicates_and_contradictions(store: Store, clock) -> None:
    _finding(store, clock, "find-1")
    _finding(store, clock, "find-2", signature="d" * 64)
    _finding(store, clock, "find-3", signature="e" * 64, status="disputed")
    run_fast(_ctx(store, clock))
    counts = run_phase(_ctx(store, clock))
    first, second, third = (hypothesis_id(x) for x in ("find-1", "find-2", "find-3"))
    assert ("duplicates", second, first) in _relations(store, NodeType.MEMORY, first)
    assert ("contradicts", third, first) in _relations(store, NodeType.MEMORY, first)
    assert counts["duplicates"] == 1 and counts["contradictions"] >= 1
    restructure = RecordStore(store).latest(ImprovementProposal, proposal_id("memory_restructure", second, 1))
    assert restructure is not None and restructure.proposed_changes[0].value == "superseded"


# --- the prune cycle with the real loops --------------------------------------------------------------------


def test_maintain_runs_the_real_loops_end_to_end(store: Store, clock) -> None:
    _finding(store, clock)
    report = maintain(store, clock=clock, milestone=True)
    by = {r.loop.value: r for r in report.runs}
    assert by["fast"].status == "completed" and by["fast"].counts["created"] == 1
    assert by["phase"].status == "completed" and by["phase"].counts["proposed"] == 1
    assert by["session"].status == "skipped"
    with store.engine.connect() as connection:
        assert connection.execute(text("SELECT count(*) FROM memory_links")).scalar() >= 3
