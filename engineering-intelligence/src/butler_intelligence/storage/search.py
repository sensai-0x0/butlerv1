"""Candidate-generation search over active knowledge.

Uses SQLite FTS5 when available to narrow a large corpus; otherwise falls back to all active
ids. Final scoring always happens in `retrieval.lexical` so results are identical either way.
"""

from __future__ import annotations

from collections.abc import Sequence

from .database import Database

FTS_CANDIDATE_LIMIT = 200


def _fts_query(terms: Sequence[str]) -> str:
    # Quote every term so user text can never inject FTS5 operators.
    safe = ['"' + t.replace('"', "") + '"' for t in terms if t.replace('"', "")]
    return " OR ".join(safe)


def candidate_ids(db: Database, terms: Sequence[str], limit: int = FTS_CANDIDATE_LIMIT) -> list[str]:
    if db.fts5_enabled and terms:
        query = _fts_query(terms)
        if query:
            rows = db.conn.execute(
                "SELECT knowledge_id FROM knowledge_fts WHERE knowledge_fts MATCH ? ORDER BY rank LIMIT ?",
                (query, limit),
            ).fetchall()
            return [r[0] for r in rows]
    rows = db.conn.execute(
        "SELECT id FROM knowledge WHERE status = 'active' ORDER BY created_at DESC LIMIT ?", (limit,)
    ).fetchall()
    return [r[0] for r in rows]
