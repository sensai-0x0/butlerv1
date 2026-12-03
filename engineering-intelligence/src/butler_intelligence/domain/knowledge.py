"""Approved, versioned knowledge — the only memory that is ever injected into agent context."""

from __future__ import annotations

from dataclasses import dataclass, field, replace
from datetime import datetime
from enum import StrEnum

from ._common import new_id, utc_now
from .evidence import Evidence


class KnowledgeKind(StrEnum):
    RULE = "rule"
    DECISION = "decision"  # ADR
    PATTERN = "pattern"
    PITFALL = "pitfall"
    REGRESSION = "regression"
    RUNBOOK = "runbook"


class KnowledgeStatus(StrEnum):
    ACTIVE = "active"
    SUPERSEDED = "superseded"
    RETIRED = "retired"


@dataclass(frozen=True, slots=True)
class Provenance:
    proposed_by: str
    approved_by: str
    source_session: str
    candidate_id: str
    content_hash: str


@dataclass(frozen=True, slots=True)
class KnowledgeItem:
    key: str
    version: int
    kind: KnowledgeKind
    title: str
    body: str
    scope: tuple[str, ...]
    confidence: float
    evidence: tuple[Evidence, ...]
    provenance: Provenance
    status: KnowledgeStatus = KnowledgeStatus.ACTIVE
    supersedes: str | None = None
    superseded_by: str | None = None
    created_at: datetime = field(default_factory=utc_now)
    id: str = field(default_factory=lambda: new_id("kn"))
    agent: str | None = None  # retrieved only by this specialist agent; None means shared

    def __post_init__(self) -> None:
        if self.version < 1:
            raise ValueError("KnowledgeItem.version must be >= 1")
        if not 0.0 <= self.confidence <= 1.0:
            raise ValueError("KnowledgeItem.confidence must be within [0, 1]")

    @property
    def is_active(self) -> bool:
        return self.status is KnowledgeStatus.ACTIVE

    def superseded(self, by_id: str) -> KnowledgeItem:
        return replace(self, status=KnowledgeStatus.SUPERSEDED, superseded_by=by_id)

    def retired(self) -> KnowledgeItem:
        return replace(self, status=KnowledgeStatus.RETIRED)

    def applies_to(self, path: str) -> bool:
        if not self.scope:
            return True
        return any(path.startswith(prefix.rstrip("*")) for prefix in self.scope)
