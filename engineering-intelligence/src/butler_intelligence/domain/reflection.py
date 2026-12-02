"""Deterministic end-of-session summary: what happened, what failed, what to propose."""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime

from ._common import new_id, utc_now


@dataclass(frozen=True, slots=True)
class Reflection:
    session_id: str
    experience_count: int
    failure_count: int
    tools_used: tuple[tuple[str, int], ...]
    files_touched: tuple[str, ...]
    highlights: tuple[str, ...]
    candidate_ids: tuple[str, ...] = ()
    created_at: datetime = field(default_factory=utc_now)
    id: str = field(default_factory=lambda: new_id("refl"))

    @property
    def failure_rate(self) -> float:
        return 0.0 if self.experience_count == 0 else self.failure_count / self.experience_count
