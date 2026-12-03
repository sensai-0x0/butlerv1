"""Postgres repository for the normative register (migration 0008). Only `apply` writes, inside the sync flag."""

from __future__ import annotations

from collections.abc import Mapping, Sequence
from dataclasses import replace
from datetime import datetime
from typing import Any

import psycopg

from ...domain.memory import Lifecycle, MemoryScope, MemoryType
from ...domain.normative import NormKind, NormSource, NormStatus, authority_of
from .records import record_params, with_record

COLUMNS = ("kind", "number", "title", "path", "status", "scope", "decided_on", "content_hash", "synced_at")
NORM_INSERT = with_record("butler_intel.normative_sources", COLUMNS)


def _norm(row: Mapping[str, Any]) -> NormSource:
    return NormSource(
        id=row["id"],
        kind=NormKind(row["kind"]),
        title=row["title"],
        path=row["path"],
        status=NormStatus(row["status"]),
        content_hash=row["content_hash"],
        number=row["number"],
        scope=tuple(row["scope"]),
        decided_on=row["decided_on"],
    )


def _values(s: NormSource, synced_at: datetime) -> dict[str, Any]:
    return {
        "kind": s.kind.value,
        "number": s.number,
        "title": s.title,
        "path": s.path,
        "status": s.status.value,
        "scope": list(s.scope),
        "decided_on": s.decided_on,
        "content_hash": s.content_hash,
        "synced_at": synced_at,
    }


class PgNormative:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def list(self) -> list[NormSource]:
        rows = self._conn.execute("SELECT * FROM butler_intel.normative_sources ORDER BY kind, number, id").fetchall()
        return [_norm(r) for r in rows]

    def _update(self, source: NormSource, synced_at: datetime) -> None:
        assignments = ", ".join(f"{c} = %({c})s" for c in COLUMNS)
        self._conn.execute(
            f"UPDATE butler_intel.normative_sources SET {assignments} WHERE id = %(id)s",
            {**_values(source, synced_at), "id": source.id},
        )
        self._conn.execute(
            "UPDATE butler_intel.memory_records SET authority = %s WHERE ref = %s",
            (authority_of(source.status).value, source.id),
        )

    def apply(self, sources: Sequence[NormSource], synced_at: datetime) -> dict[str, int]:
        """Make the register mirror `sources`: add new, update changed, mark vanished files removed."""
        counts = {"added": 0, "updated": 0, "unchanged": 0, "removed": 0}
        with self._conn.transaction():
            self._conn.execute("SET LOCAL butler_intel.normative_sync = 'on'")
            existing = {n.id: n for n in self.list()}
            for source in sources:
                current = existing.pop(source.id, None)
                if current is None:
                    record = record_params(
                        source.id,
                        MemoryType.NORMATIVE,
                        MemoryScope.SHARED,
                        authority_of(source.status),
                        Lifecycle.UNTIL_SUPERSEDED,
                        synced_at,
                    )
                    self._conn.execute(NORM_INSERT, {**record, **_values(source, synced_at)})
                    counts["added"] += 1
                elif _values(current, synced_at) != _values(source, synced_at):
                    self._update(source, synced_at)
                    counts["updated"] += 1
                else:
                    counts["unchanged"] += 1
            for gone in existing.values():
                if gone.status is not NormStatus.REMOVED:
                    self._update(replace(gone, status=NormStatus.REMOVED), synced_at)
                    counts["removed"] += 1
        return counts
