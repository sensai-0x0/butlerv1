"""Reflection persistence (stored as a JSON payload; reflections are append-only)."""

from __future__ import annotations

import json

from ...domain._common import iso, parse_iso
from ...domain.reflection import Reflection
from ..database import Database


def _payload(r: Reflection) -> str:
    return json.dumps(
        {
            "experience_count": r.experience_count,
            "failure_count": r.failure_count,
            "tools_used": [list(p) for p in r.tools_used],
            "files_touched": list(r.files_touched),
            "highlights": list(r.highlights),
            "candidate_ids": list(r.candidate_ids),
        }
    )


class ReflectionRepository:
    def __init__(self, db: Database) -> None:
        self._db = db

    def add(self, reflection: Reflection) -> Reflection:
        self._db.conn.execute(
            "INSERT INTO reflections (id, session_id, payload, created_at) VALUES (?, ?, ?, ?)",
            (reflection.id, reflection.session_id, _payload(reflection), iso(reflection.created_at)),
        )
        return reflection

    def latest(self, session_id: str | None = None) -> Reflection | None:
        if session_id is None:
            row = self._db.conn.execute(
                "SELECT * FROM reflections ORDER BY created_at DESC, rowid DESC LIMIT 1"
            ).fetchone()
        else:
            row = self._db.conn.execute(
                "SELECT * FROM reflections WHERE session_id = ? ORDER BY created_at DESC, rowid DESC LIMIT 1",
                (session_id,),
            ).fetchone()
        if row is None:
            return None
        data = json.loads(row["payload"])
        return Reflection(
            id=row["id"],
            session_id=row["session_id"],
            experience_count=data["experience_count"],
            failure_count=data["failure_count"],
            tools_used=tuple((str(n), int(c)) for n, c in data["tools_used"]),
            files_touched=tuple(data["files_touched"]),
            highlights=tuple(data["highlights"]),
            candidate_ids=tuple(data["candidate_ids"]),
            created_at=parse_iso(row["created_at"]),
        )
