"""Integrity checks for the Supervisor's memory (the engineering-memory `check`, for supervisor.sqlite).

Errors: a lifecycle move the rules forbid; a governed state (promoted, rejected, retired, or any change after
promoted) with no applied approval behind it; a link whose endpoint does not exist.
Warnings: hypotheses past expiry that a prune has not yet expired; a loop whose latest run failed; loops overdue
(prunes are not running); a store never maintained.
"""

from __future__ import annotations

from dataclasses import dataclass
from itertools import pairwise

from sqlalchemy import select

from butler_supervisor.domain.lifecycle import GOVERNED, MemoryLifecycle, can_move
from butler_supervisor.domain.links import LinkRelation, NodeType
from butler_supervisor.domain.loops import PHASE_PERIOD_US, MemoryLoop
from butler_supervisor.domain.memory import MemoryType, SupervisorMemoryRecord
from butler_supervisor.maintenance.queries import ids
from butler_supervisor.storage.clock import to_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.loop_runs import LoopRuns
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES

ENDPOINTS = {
    NodeType.MEMORY: ("supervisor_memory", "memory_id"),
    NodeType.FINDING: ("findings", "finding_id"),
    NodeType.REFLECTION: ("reflections", "reflection_id"),
    NodeType.EVIDENCE: ("evidence_records", "evidence_id"),
    NodeType.PROPOSAL: ("improvement_proposals", "proposal_id"),
    NodeType.AMENDMENT: ("memory_amendments", "amendment_id"),
}
TERMINAL = frozenset({MemoryLifecycle.EXPIRED, MemoryLifecycle.RETIRED, MemoryLifecycle.SUPERSEDED,
                      MemoryLifecycle.REJECTED, MemoryLifecycle.PROMOTED})


@dataclass(frozen=True)
class Issue:
    severity: str  # error | warning
    code: str
    message: str
    ref: str = ""


def _applied_proposals(store: Store) -> set[str]:
    table = TABLES["audit_events"]
    query = select(table.c.target_id).where(table.c.action == "memory.lifecycle.applied")
    with store.engine.connect() as connection:
        return set(connection.execute(query).scalars())


def _history_issues(store: Store, records: RecordStore, links: MemoryLinks, now_us: int) -> list[Issue]:
    issues: list[Issue] = []
    applied = _applied_proposals(store)
    for memory_id in ids(store, "supervisor_memory", "memory_id"):
        history = records.history(SupervisorMemoryRecord, memory_id)
        states = [r.effective_lifecycle for r in history]
        for before, after in pairwise(states):
            if before is not after and not can_move(history[0].memory_type, before, after):
                issues.append(Issue("error", "illegal-move", f"{memory_id}: {before.value} → {after.value}", memory_id))
        governed = any(s in GOVERNED for s in states) or MemoryLifecycle.PROMOTED in states[:-1]
        proposals = {x.source_id for x in links.to_node(NodeType.MEMORY, memory_id)
                     if x.relation is LinkRelation.PROPOSES}
        if governed and not proposals & applied:
            issues.append(Issue("error", "unapproved-change",
                                f"{memory_id} reached a governed state without an applied approval", memory_id))
        latest = history[-1]
        overdue = latest.expires_at is not None and to_us(latest.expires_at) <= now_us
        if latest.memory_type is MemoryType.HYPOTHESIS and overdue and latest.effective_lifecycle not in TERMINAL:
            issues.append(Issue("warning", "overdue-hypothesis",
                                f"{memory_id} is past expiry; the next phase loop expires it", memory_id))
    return issues


def _amendment_issues(store: Store, records: RecordStore, links: MemoryLinks) -> list[Issue]:
    """Amendments must point at a real revision, and approved memory is amended only by an approved proposal."""
    from butler_supervisor.domain.amendments import AmendmentStatus
    from butler_supervisor.maintenance.phase import amendment_proposal_id
    from butler_supervisor.storage.amendments import Amendments

    applied = _applied_proposals(store)
    issues: list[Issue] = []
    for amendment_id in ids(store, "memory_amendments", "amendment_id"):
        amendment = Amendments(store).latest(amendment_id)
        history = records.history(SupervisorMemoryRecord, amendment.memory_id)
        if amendment.base_revision > len(history):
            issues.append(Issue("error", "amendment-orphan", f"{amendment_id} amends a revision that does not "
                                "exist", amendment_id))
            continue
        promoted = history[-1].effective_lifecycle is MemoryLifecycle.PROMOTED or any(
            x.relation is LinkRelation.PROMOTED_TO for x in links.to_node(NodeType.MEMORY, amendment.memory_id))
        proposal = amendment_proposal_id(amendment.memory_id, amendment_id)
        if promoted and amendment.status is AmendmentStatus.APPLIED and proposal not in applied:
            issues.append(Issue("error", "unapproved-amendment", f"{amendment_id} changes approved memory "
                                f"{amendment.memory_id} without an applied approval", amendment_id))
    return issues


def _link_issues(store: Store, links: MemoryLinks) -> list[Issue]:
    known = {node: set(ids(store, *where)) for node, where in ENDPOINTS.items()}
    issues = []
    for link in links.all():
        missing = [f"{t.value} {i}" for t, i in ((link.source_type, link.source_id), (link.target_type, link.target_id))
                   if i not in known[t]]
        if missing:
            issues.append(Issue("error", "dangling-link",
                                f"{link.relation.value} link points at missing {', '.join(missing)}", link.link_id))
    return issues


def _loop_issues(store: Store, now_us: int) -> list[Issue]:
    recent = LoopRuns(store).recent(limit=60)
    if not recent:
        return [Issue("warning", "never-maintained", "no prune has run; schedule butler-supervisor maintain")]
    latest = {}
    for run in recent:  # newest first
        latest.setdefault(run.loop, run)
    issues = [Issue("warning", "loop-failed", f"the {loop.value} loop's latest run failed ({run.reason})", run.run_id)
              for loop, run in latest.items() if run.status == "failed"]
    phase = latest.get(MemoryLoop.PHASE)
    if phase is not None and phase.next_due_us is not None and now_us - phase.next_due_us > PHASE_PERIOD_US:
        issues.append(Issue("warning", "loop-overdue", "the phase loop is more than a period overdue; prunes "
                            "are not running", phase.run_id))
    return issues


def check_memory(store: Store, now_us: int) -> list[Issue]:
    records, links = RecordStore(store), MemoryLinks(store)
    return (_history_issues(store, records, links, now_us) + _amendment_issues(store, records, links)
            + _link_issues(store, links) + _loop_issues(store, now_us))
