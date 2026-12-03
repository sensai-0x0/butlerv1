"""Postgres repository for typed links between memory records (migration 0004).

Links join records by reference; the database resolves references to UUIDs and its trigger refuses
relations the memory model does not allow.
"""

from __future__ import annotations

import psycopg

from ...domain.link import LinkRelation, MemoryLink


class PgLinks:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def add(self, link: MemoryLink) -> bool:
        """True when a new link was written; False when either record is absent or the link exists."""
        cur = self._conn.execute(
            "INSERT INTO butler_intel.memory_links (source_id, target_id, relation, note, created_at)"
            " SELECT s.id, t.id, %s, %s, %s FROM butler_intel.memory_records s, butler_intel.memory_records t"
            " WHERE s.ref = %s AND t.ref = %s ON CONFLICT (source_id, target_id, relation) DO NOTHING",
            (link.relation.value, link.note, link.created_at, link.source_ref, link.target_ref),
        )
        return cur.rowcount == 1

    def for_ref(self, ref: str) -> list[MemoryLink]:
        """Every link that starts or ends at `ref`, oldest first."""
        rows = self._conn.execute(
            "SELECT s.ref AS source_ref, t.ref AS target_ref, l.relation, l.note, l.created_at"
            " FROM butler_intel.memory_links l"
            " JOIN butler_intel.memory_records s ON s.id = l.source_id"
            " JOIN butler_intel.memory_records t ON t.id = l.target_id"
            " WHERE s.ref = %(r)s OR t.ref = %(r)s ORDER BY l.created_at, l.id",
            {"r": ref},
        ).fetchall()
        return [
            MemoryLink(r["source_ref"], r["target_ref"], LinkRelation(r["relation"]), r["note"], r["created_at"])
            for r in rows
        ]
