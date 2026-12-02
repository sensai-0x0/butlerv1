"""Provenance: every knowledge item records who proposed it, who approved it, and from where."""

from __future__ import annotations

from ..domain.approval import ApprovalDecision
from ..domain.candidate import KnowledgeCandidate
from ..domain.knowledge import Provenance
from .versioning import content_hash


def build_provenance(candidate: KnowledgeCandidate, decision: ApprovalDecision) -> Provenance:
    if decision.candidate_id != candidate.id:
        raise ValueError("Approval decision does not belong to this candidate")
    return Provenance(
        proposed_by=candidate.proposed_by,
        approved_by=decision.reviewer,
        source_session=candidate.source_session,
        candidate_id=candidate.id,
        content_hash=content_hash(candidate.title, candidate.body, candidate.scope),
    )


def describe(provenance: Provenance) -> str:
    return (
        f"proposed by {provenance.proposed_by}, approved by {provenance.approved_by}, "
        f"session {provenance.source_session}, hash {provenance.content_hash}"
    )
