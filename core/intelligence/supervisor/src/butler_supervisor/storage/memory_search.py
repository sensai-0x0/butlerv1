"""Search the Supervisor's own memory (ADR-0023): FTS5 + recency, latest revision only, unexpired, typed.

Rows whose latest lifecycle is refuted, rejected, expired, retired or superseded are never returned. Rows written
before schema v2 have no lifecycle and count as their type's default (open or active).
"""

from __future__ import annotations

import re
from collections.abc import Sequence
from dataclasses import dataclass

from sqlalchemy import text

from butler_supervisor.domain.lifecycle import SEARCH_EXCLUDED
from butler_supervisor.domain.memory import MemoryType
from butler_supervisor.storage.clock import Clock, system_clock
from butler_supervisor.storage.database import Store

MAX_RESULTS = 8
_EXCLUDED = ", ".join(f"'{state.value}'" for state in sorted(SEARCH_EXCLUDED))  # fixed enum values
_TERM = re.compile(r"[A-Za-z0-9]{2,}")


@dataclass(frozen=True)
class MemoryHit:
    memory_id: str
    revision: int
    memory_type: str
    epistemic_status: str
    title: str
    summary: str
    confidence: float
    rank: float


def fts_query(query: str) -> str | None:
    """Untrusted text → a safe FTS5 expression: bare terms, prefix-matched, OR-ed (no operators pass through)."""
    terms = list(dict.fromkeys(t.lower() for t in _TERM.findall(query)))[:12]
    return " OR ".join(f'"{t}"*' for t in terms) or None


def search(store: Store, query: str, *, types: Sequence[MemoryType] = (), limit: int = MAX_RESULTS,
           clock: Clock = system_clock) -> list[MemoryHit]:
    expression = fts_query(query)
    if expression is None:
        return []
    type_filter = ""
    params: dict[str, object] = {"q": expression, "now": clock(), "limit": max(1, min(limit, MAX_RESULTS))}
    if types:
        names = [f":t{i}" for i in range(len(types))]
        type_filter = f"AND m.memory_type IN ({', '.join(names)})"
        params |= {f"t{i}": t.value for i, t in enumerate(types)}
    sql = f"""
        SELECT m.memory_id, m.revision, m.memory_type, m.epistemic_status, m.title, m.summary, m.confidence,
               bm25(supervisor_memory_fts) AS rank
        FROM supervisor_memory_fts JOIN supervisor_memory m ON m.rowid = supervisor_memory_fts.rowid
        WHERE supervisor_memory_fts MATCH :q
          AND m.revision = (SELECT MAX(revision) FROM supervisor_memory WHERE memory_id = m.memory_id)
          AND (m.expires_at_us IS NULL OR m.expires_at_us > :now) {type_filter}
          AND (m.lifecycle IS NULL OR m.lifecycle NOT IN ({_EXCLUDED}))
        ORDER BY rank, m.created_at_us DESC LIMIT :limit
    """
    with store.engine.connect() as connection:
        return [MemoryHit(*row) for row in connection.execute(text(sql), params).all()]
