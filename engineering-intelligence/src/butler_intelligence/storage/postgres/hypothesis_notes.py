"""Postgres repository for the hypothesis lifecycle's append-only notes (migration 0005)."""

from __future__ import annotations

import psycopg

from ...domain.candidate import CandidateStatus
from ...domain.hypothesis import HypothesisNote, NoteKind


def _status(raw: str | None) -> CandidateStatus | None:
    return CandidateStatus(raw) if raw else None


class PgHypothesisNotes:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def add(self, note: HypothesisNote) -> HypothesisNote:
        self._conn.execute(
            "INSERT INTO butler_intel.hypothesis_notes (hypothesis_id, kind, text, recorded_by, status_from, status_to,"
            " recorded_at) VALUES (%s, %s, %s, %s, %s, %s, %s)",
            (
                note.hypothesis_id,
                note.kind.value,
                note.text,
                note.recorded_by,
                note.status_from.value if note.status_from else None,
                note.status_to.value if note.status_to else None,
                note.recorded_at,
            ),
        )
        return note

    def for_hypothesis(self, hypothesis_id: str) -> list[HypothesisNote]:
        rows = self._conn.execute(
            "SELECT * FROM butler_intel.hypothesis_notes WHERE hypothesis_id = %s ORDER BY recorded_at, seq",
            (hypothesis_id,),
        ).fetchall()
        return [
            HypothesisNote(
                hypothesis_id=r["hypothesis_id"],
                kind=NoteKind(r["kind"]),
                text=r["text"],
                recorded_by=r["recorded_by"],
                status_from=_status(r["status_from"]),
                status_to=_status(r["status_to"]),
                recorded_at=r["recorded_at"],
            )
            for r in rows
        ]
