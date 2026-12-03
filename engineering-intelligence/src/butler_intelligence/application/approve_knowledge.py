"""Use case: a human approves or rejects a pending candidate (atomically)."""

from __future__ import annotations

from ..domain.approval import ApprovalDecision, Verdict
from ..domain.knowledge import KnowledgeItem
from ..governance import GovernanceError
from ..governance.approval import decide, materialize
from ..governance.versioning import active_item, next_version
from . import Workspace
from .memory_links import link_knowledge_provenance


def _load_pending(ws: Workspace, candidate_id: str):
    candidate = ws.candidates.get(candidate_id)
    if candidate is None:
        raise GovernanceError(f"Unknown candidate {candidate_id}")
    return candidate


def approve(ws: Workspace, candidate_id: str, reviewer: str, rationale: str) -> KnowledgeItem:
    with ws.store.transaction():
        candidate = _load_pending(ws, candidate_id)
        decision, updated = decide(candidate, Verdict.APPROVE, reviewer, rationale, now=ws.clock())
        history = ws.knowledge.history(candidate.key)
        current = active_item(history)
        if current and candidate.supersedes_key != candidate.key:
            raise GovernanceError(f"Key {candidate.key!r} is active; candidate must declare supersession")
        item = materialize(updated, decision, version=next_version(history), supersedes=current.id if current else None)
        if current:
            ws.knowledge.update_status(current.superseded(item.id))
        ws.knowledge.add(item)
        link_knowledge_provenance(ws, item)
        ws.candidates.set_status(updated)
        ws.candidates.record_decision(decision)
    return item


def reject(ws: Workspace, candidate_id: str, reviewer: str, rationale: str) -> ApprovalDecision:
    with ws.store.transaction():
        candidate = _load_pending(ws, candidate_id)
        decision, updated = decide(candidate, Verdict.REJECT, reviewer, rationale, now=ws.clock())
        ws.candidates.set_status(updated)
        ws.candidates.record_decision(decision)
    return decision
