"""Phase loop: what a phase taught, consolidated across sessions when a milestone completes.

A review is an append-only record. Its insights are observations; the ones worth keeping are
filed as candidates, so promotion to knowledge still needs a named person.
"""

from __future__ import annotations

import re
from dataclasses import dataclass, field
from datetime import datetime
from enum import StrEnum

from ._common import new_id, utc_now
from .evidence import Evidence
from .knowledge import KnowledgeKind

PHASE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]{0,39}$")
MAX_INSIGHT_TITLE_CHARS = 120
MAX_INSIGHT_DETAIL_CHARS = 600


class InsightKind(StrEnum):
    RECURRING_FAILURE = "recurring_failure"
    DECISION_CHURN = "decision_churn"
    REVIEW_BACKLOG = "review_backlog"
    DORMANT_KNOWLEDGE = "dormant_knowledge"
    EVAL_TREND = "eval_trend"


@dataclass(frozen=True, slots=True)
class Insight:
    kind: InsightKind
    title: str
    detail: str
    sessions: int = 0
    evidence: tuple[Evidence, ...] = ()
    proposes: KnowledgeKind | None = None  # set when the insight should become a candidate
    key: str | None = None

    def __post_init__(self) -> None:
        if not self.title.strip() or len(self.title) > MAX_INSIGHT_TITLE_CHARS:
            raise ValueError(f"insight title is required and must be <= {MAX_INSIGHT_TITLE_CHARS} chars")
        if len(self.detail) > MAX_INSIGHT_DETAIL_CHARS:
            raise ValueError(f"insight detail exceeds {MAX_INSIGHT_DETAIL_CHARS} chars")
        if (self.proposes is None) != (self.key is None):
            raise ValueError("an insight proposes a candidate only with both a kind and a key")


@dataclass(frozen=True, slots=True)
class PhaseReview:
    phase: str
    window_start: datetime
    window_end: datetime
    metrics: tuple[tuple[str, float], ...]
    insights: tuple[Insight, ...]
    created_by: str
    candidate_ids: tuple[str, ...] = ()
    created_at: datetime = field(default_factory=utc_now)
    id: str = field(default_factory=lambda: new_id("phase"))

    def __post_init__(self) -> None:
        if not PHASE_RE.match(self.phase):
            raise ValueError("phase must be 1-40 chars of letters, digits, '.', '_' or '-'")
        if self.window_start > self.window_end:
            raise ValueError("phase window must start before it ends")
        if not self.created_by.strip():
            raise ValueError("created_by is required")
