"""Experience persistence with time-based retention."""

from __future__ import annotations

import sqlite3
from datetime import datetime

from ...domain._common import iso, parse_iso
from ...domain.experience import Experience, ExperienceKind
from ..database import Database
from ._codec import dump_pairs, load_pairs


def _row_to_experience(row: sqlite3.Row) -> Experience:
    return Experience(
        id=row["id"],
        session_id=row["session_id"],
        kind=ExperienceKind(row["kind"]),
        summary=row["summary"],
        source=row["source"],
        attributes=load_pairs(row["attributes"]),
        occurred_at=parse_iso(row["occurred_at"]),
    )


class ExperienceRepository:
    def __init__(self, db: Database) -> None:
        self._db = db

    def add(self, experience: Experience) -> Experience:
        self._db.conn.execute(
            "INSERT INTO experiences (id, session_id, kind, summary, source, attributes, occurred_at)"
            " VALUES (?, ?, ?, ?, ?, ?, ?)",
            (
                experience.id,
                experience.session_id,
                experience.kind.value,
                experience.summary,
                experience.source,
                dump_pairs(experience.attributes),
                iso(experience.occurred_at),
            ),
        )
        return experience

    def for_session(self, session_id: str) -> list[Experience]:
        rows = self._db.conn.execute(
            "SELECT * FROM experiences WHERE session_id = ? ORDER BY occurred_at, rowid", (session_id,)
        ).fetchall()
        return [_row_to_experience(r) for r in rows]

    def recent(self, limit: int = 100, kind: ExperienceKind | None = None) -> list[Experience]:
        if kind is None:
            rows = self._db.conn.execute(
                "SELECT * FROM experiences ORDER BY occurred_at DESC, rowid DESC LIMIT ?", (limit,)
            ).fetchall()
        else:
            rows = self._db.conn.execute(
                "SELECT * FROM experiences WHERE kind = ? ORDER BY occurred_at DESC, rowid DESC LIMIT ?",
                (kind.value, limit),
            ).fetchall()
        return [_row_to_experience(r) for r in rows]

    def prune_before(self, cutoff: datetime) -> int:
        cur = self._db.conn.execute("DELETE FROM experiences WHERE occurred_at < ?", (iso(cutoff),))
        return cur.rowcount
