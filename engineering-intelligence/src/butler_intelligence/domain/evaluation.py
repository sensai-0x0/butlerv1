"""Evaluation cases and reports for retrieval quality and session health."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime

from ._common import new_id, utc_now


@dataclass(frozen=True, slots=True)
class EvalCase:
    id: str
    query: str
    expected_keys: tuple[str, ...]
    path: str = ""


@dataclass(frozen=True, slots=True)
class EvalCaseResult:
    case_id: str
    retrieved_keys: tuple[str, ...]
    recall: float
    precision: float
    reciprocal_rank: float


@dataclass(frozen=True, slots=True)
class EvalReport:
    dataset: str
    k: int
    results: tuple[EvalCaseResult, ...]
    metrics: tuple[tuple[str, float], ...]
    passed: bool
    created_at: datetime = field(default_factory=utc_now)
    id: str = field(default_factory=lambda: new_id("eval"))

    def metric(self, name: str) -> float:
        return dict(self.metrics)[name]
