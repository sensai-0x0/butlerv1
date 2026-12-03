"""Proposed knowledge awaiting human review. Candidates are never retrieved into context."""

from __future__ import annotations

from dataclasses import dataclass, field, replace
from datetime import datetime
from enum import StrEnum

from ._common import new_id, utc_now
from .evidence import Evidence
from .knowledge import KnowledgeKind


class CandidateStatus(StrEnum):
    """A hypothesis's lifecycle (butlers-memory.md, type 5). Stored names predate the lifecycle:
    `pending` means **open** and `approved` means **promoted** to durable knowledge."""

    PENDING = "pending"  # open: proposed, not yet looked into
    INVESTIGATING = "investigating"  # a verification method is being applied
    SUPPORTED = "supported"  # evidence agrees; ready for a person to promote
    REFUTED = "refuted"  # evidence disagrees; can only be rejected or reinvestigated
    APPROVED = "approved"  # promoted by a named person
    REJECTED = "rejected"  # rejected by a named person


UNDECIDED: frozenset[CandidateStatus] = frozenset(
    {CandidateStatus.PENDING, CandidateStatus.INVESTIGATING, CandidateStatus.SUPPORTED, CandidateStatus.REFUTED}
)
MAX_VERIFICATION_CHARS = 500


@dataclass(frozen=True, slots=True)
class KnowledgeCandidate:
    key: str
    kind: KnowledgeKind
    title: str
    body: str
    proposed_by: str
    source_session: str
    evidence: tuple[Evidence, ...]
    scope: tuple[str, ...] = ()
    confidence: float = 0.5
    supersedes_key: str | None = None
    status: CandidateStatus = CandidateStatus.PENDING
    created_at: datetime = field(default_factory=utc_now)
    id: str = field(default_factory=lambda: new_id("cand"))
    verification_method: str = ""
    agent: str | None = None  # a specialist agent this memory belongs to; None means shared

    def __post_init__(self) -> None:
        if len(self.verification_method) > MAX_VERIFICATION_CHARS:
            raise ValueError(f"verification method exceeds {MAX_VERIFICATION_CHARS} chars")

    @property
    def is_pending(self) -> bool:
        """Still awaiting a person's decision (open, investigating, supported or refuted)."""
        return self.status in UNDECIDED

    def with_status(self, status: CandidateStatus) -> KnowledgeCandidate:
        return replace(self, status=status)
