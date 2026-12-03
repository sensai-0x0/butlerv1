"""Memory evaluation cases (the guide's MemoryEvalCase, made deterministic).

A case asks: for this query, does an agent see what it must (required), never see what it must not
(forbidden: superseded or proposed sources, stale keys), get warned where memory is contested
(warnings), and is everything it sees traceable to an approved hypothesis with evidence (provenance)?
"""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass, field

CATEGORIES = frozenset({"retrieval", "conflict", "staleness", "provenance", "regression", "authority"})


@dataclass(frozen=True, slots=True)
class MemoryEvalCase:
    id: str
    category: str
    query: str
    path: str = ""
    agent: str | None = None
    required: tuple[str, ...] = ()  # "ADR-0011", a rule path, or a knowledge key
    forbidden: tuple[str, ...] = ()
    warnings: tuple[tuple[str, str], ...] = ()  # (knowledge key, expected ⚠ note substring)


@dataclass(frozen=True, slots=True)
class MemoryView:
    """What an agent sees for a query: authoritative sources, then memory with its notes, by key."""

    norms: tuple[str, ...]
    knowledge: tuple[str, ...]
    notes: Mapping[str, tuple[str, ...]] = field(default_factory=dict)
    provenance_ok: Mapping[str, bool] = field(default_factory=dict)

    @property
    def shown(self) -> tuple[str, ...]:
        return self.norms + self.knowledge


@dataclass(frozen=True, slots=True)
class MemoryCaseResult:
    case_id: str
    category: str
    scores: Mapping[str, float]
    missing: tuple[str, ...] = ()
    shown_forbidden: tuple[str, ...] = ()
    unwarned: tuple[str, ...] = ()

    @property
    def passed(self) -> bool:
        return all(value >= 1.0 for value in self.scores.values())
