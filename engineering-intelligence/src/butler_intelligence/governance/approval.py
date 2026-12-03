"""Approval state machine: pending -> approved | rejected. Only humans decide."""

from __future__ import annotations

from datetime import datetime

from ..domain._common import utc_now
from ..domain.approval import ApprovalDecision, Verdict
from ..domain.candidate import CandidateStatus, KnowledgeCandidate
from ..domain.hypothesis import can_transition
from ..domain.knowledge import KnowledgeItem
from . import GovernanceError
from .policy import is_human_reviewer, validate_candidate
from .provenance import build_provenance

MIN_RATIONALE_CHARS = 5


def decide(
    candidate: KnowledgeCandidate,
    verdict: Verdict,
    reviewer: str,
    rationale: str,
    now: datetime | None = None,
) -> tuple[ApprovalDecision, KnowledgeCandidate]:
    if not candidate.is_pending:
        raise GovernanceError(f"Candidate {candidate.id} is already {candidate.status.value}")
    target = CandidateStatus.APPROVED if verdict is Verdict.APPROVE else CandidateStatus.REJECTED
    if not can_transition(candidate.status, target):
        raise GovernanceError(
            f"Candidate {candidate.id} is {candidate.status.value} and cannot be promoted; "
            "reject it or investigate again"
        )
    if not is_human_reviewer(reviewer):
        raise GovernanceError("Only a named human reviewer may approve or reject knowledge")
    if len(rationale.strip()) < MIN_RATIONALE_CHARS:
        raise GovernanceError(f"A rationale of at least {MIN_RATIONALE_CHARS} chars is required")
    if verdict is Verdict.APPROVE:
        problems = validate_candidate(candidate)
        if problems:
            raise GovernanceError("Candidate fails policy: " + "; ".join(problems))
    decision = ApprovalDecision(
        candidate_id=candidate.id,
        verdict=verdict,
        reviewer=reviewer.strip(),
        rationale=rationale.strip(),
        decided_at=now or utc_now(),
    )
    status = CandidateStatus.APPROVED if verdict is Verdict.APPROVE else CandidateStatus.REJECTED
    return decision, candidate.with_status(status)


def materialize(
    candidate: KnowledgeCandidate,
    decision: ApprovalDecision,
    version: int,
    supersedes: str | None = None,
) -> KnowledgeItem:
    if decision.verdict is not Verdict.APPROVE:
        raise GovernanceError("Only approved candidates become knowledge")
    return KnowledgeItem(
        key=candidate.key,
        version=version,
        kind=candidate.kind,
        title=candidate.title.strip(),
        body=candidate.body.strip(),
        scope=candidate.scope,
        confidence=candidate.confidence,
        evidence=candidate.evidence,
        provenance=build_provenance(candidate, decision),
        supersedes=supersedes,
        created_at=decision.decided_at,
        agent=candidate.agent,
    )
