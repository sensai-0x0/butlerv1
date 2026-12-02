"""Proposed knowledge awaiting human review. Candidates are never retrieved into context."""

from __future__ import annotations

from dataclasses import dataclass, field, replace
from datetime import datetime
from enum import StrEnum

from ._common import new_id, utc_now
from .evidence import Evidence
from .knowledge import KnowledgeKind


class CandidateStatus(StrEnum):
    PENDING = "pending"
    APPROVED = "approved"
    REJECTED = "rejected"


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

    @property
    def is_pending(self) -> bool:
        return self.status is CandidateStatus.PENDING

    def with_status(self, status: CandidateStatus) -> KnowledgeCandidate:
        return replace(self, status=status)
