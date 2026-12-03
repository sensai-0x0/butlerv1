"""Search the Supervisor's own memory (ADR-0023): FTS5 + recency, latest revision only, unexpired, typed.

Rows whose latest lifecycle is refuted, rejected, expired, retired, superseded or promoted are never returned.
Applied amendments (schema v3) are searched too, and every hit carries the effective, amended text. Rows written
before schema v2 have no lifecycle and count as their type's default (open or active).
"""

from __future__ import annotations

import re
from collections.abc import Sequence
from dataclasses import dataclass, replace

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


_APPLIED_MATCH = """
    SELECT a.memory_id AS memory_id, bm25(memory_amendment_fts) AS rank
    FROM memory_amendment_fts JOIN memory_amendments a ON a.rowid = memory_amendment_fts.rowid
    WHERE memory_amendment_fts MATCH :q AND a.status = 'applied'
      AND a.revision = (SELECT MAX(revision) FROM memory_amendments WHERE amendment_id = a.amendment_id)
"""


def _amended(store: Store, memory_ids: Sequence[str]) -> set[str]:
    if not memory_ids:
        return set()
    names = ", ".join(f":m{i}" for i in range(len(memory_ids)))
    sql = f"""SELECT DISTINCT a.memory_id FROM memory_amendments a WHERE a.memory_id IN ({names})
              AND a.status = 'applied'
              AND a.revision = (SELECT MAX(revision) FROM memory_amendments WHERE amendment_id = a.amendment_id)"""
    with store.engine.connect() as connection:
        return set(connection.execute(text(sql), {f"m{i}": m for i, m in enumerate(memory_ids)}).scalars())


def _overlay(store: Store, hits: list[MemoryHit]) -> list[MemoryHit]:
    """Agents read the effective view: replace text and confidence where applied amendments exist."""
    amended = _amended(store, [h.memory_id for h in hits])
    if not amended:
        return hits
    from butler_supervisor.domain.memory import SupervisorMemoryRecord
    from butler_supervisor.storage.amendments import Amendments
    from butler_supervisor.storage.records import RecordStore

    records, amendments = RecordStore(store), Amendments(store)
    result = []
    for hit in hits:
        record = records.latest(SupervisorMemoryRecord, hit.memory_id) if hit.memory_id in amended else None
        if record is None:
            result.append(hit)
            continue
        view = amendments.effective(record).record
        result.append(replace(hit, title=view.title, summary=view.summary, confidence=view.confidence))
    return result


def search(store: Store, query: str, *, types: Sequence[MemoryType] = (), limit: int = MAX_RESULTS,
           clock: Clock = system_clock) -> list[MemoryHit]:
    """Matches a memory's own text or its applied amendments' text; returns the effective (amended) view."""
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
        WITH hits AS (
            SELECT m.memory_id AS memory_id, bm25(supervisor_memory_fts) AS rank
            FROM supervisor_memory_fts JOIN supervisor_memory m ON m.rowid = supervisor_memory_fts.rowid
            WHERE supervisor_memory_fts MATCH :q
            UNION ALL {_APPLIED_MATCH}
        ), best AS (SELECT memory_id, MIN(rank) AS rank FROM hits GROUP BY memory_id)
        SELECT m.memory_id, m.revision, m.memory_type, m.epistemic_status, m.title, m.summary, m.confidence,
               best.rank AS rank
        FROM best JOIN supervisor_memory m ON m.memory_id = best.memory_id
        WHERE m.revision = (SELECT MAX(revision) FROM supervisor_memory WHERE memory_id = m.memory_id)
          AND (m.expires_at_us IS NULL OR m.expires_at_us > :now) {type_filter}
          AND (m.lifecycle IS NULL OR m.lifecycle NOT IN ({_EXCLUDED}))
        ORDER BY rank, m.created_at_us DESC LIMIT :limit
    """
    with store.engine.connect() as connection:
        hits = [MemoryHit(*row) for row in connection.execute(text(sql), params).all()]
    return _overlay(store, hits)
