"""Versioned knowledge persistence. The FTS index only ever contains active items."""

from __future__ import annotations

import json
import sqlite3

from ...domain._common import iso, parse_iso
from ...domain.knowledge import KnowledgeItem, KnowledgeKind, KnowledgeStatus, Provenance
from ..database import Database
from ._codec import dump_evidence, dump_strings, load_evidence, load_strings


def _row_to_item(row: sqlite3.Row) -> KnowledgeItem:
    return KnowledgeItem(
        id=row["id"],
        key=row["key"],
        version=row["version"],
        kind=KnowledgeKind(row["kind"]),
        title=row["title"],
        body=row["body"],
        scope=load_strings(row["scope"]),
        confidence=row["confidence"],
        evidence=load_evidence(row["evidence"]),
        provenance=Provenance(**json.loads(row["provenance"])),
        status=KnowledgeStatus(row["status"]),
        supersedes=row["supersedes"],
        superseded_by=row["superseded_by"],
        created_at=parse_iso(row["created_at"]),
    )


def _provenance_json(p: Provenance) -> str:
    return json.dumps(
        {
            "proposed_by": p.proposed_by,
            "approved_by": p.approved_by,
            "source_session": p.source_session,
            "candidate_id": p.candidate_id,
            "content_hash": p.content_hash,
        },
        sort_keys=True,
    )


class KnowledgeRepository:
    def __init__(self, db: Database) -> None:
        self._db = db

    def add(self, item: KnowledgeItem) -> KnowledgeItem:
        self._db.conn.execute(
            "INSERT INTO knowledge (id, key, version, kind, title, body, scope, confidence, evidence,"
            " provenance, status, supersedes, superseded_by, created_at)"
            " VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
            (
                item.id,
                item.key,
                item.version,
                item.kind.value,
                item.title,
                item.body,
                dump_strings(item.scope),
                item.confidence,
                dump_evidence(item.evidence),
                _provenance_json(item.provenance),
                item.status.value,
                item.supersedes,
                item.superseded_by,
                iso(item.created_at),
            ),
        )
        if item.is_active:
            self._index(item)
        return item

    def update_status(self, item: KnowledgeItem) -> None:
        self._db.conn.execute(
            "UPDATE knowledge SET status = ?, superseded_by = ? WHERE id = ?",
            (item.status.value, item.superseded_by, item.id),
        )
        if not item.is_active:
            self._unindex(item.id)

    def get(self, item_id: str) -> KnowledgeItem | None:
        row = self._db.conn.execute("SELECT * FROM knowledge WHERE id = ?", (item_id,)).fetchone()
        return _row_to_item(row) if row else None

    def history(self, key: str) -> list[KnowledgeItem]:
        rows = self._db.conn.execute("SELECT * FROM knowledge WHERE key = ? ORDER BY version", (key,)).fetchall()
        return [_row_to_item(r) for r in rows]

    def active(self, ids: list[str] | None = None) -> list[KnowledgeItem]:
        if ids is None:
            rows = self._db.conn.execute("SELECT * FROM knowledge WHERE status = 'active' ORDER BY key").fetchall()
        elif not ids:
            return []
        else:
            marks = ",".join("?" for _ in ids)
            rows = self._db.conn.execute(
                f"SELECT * FROM knowledge WHERE status = 'active' AND id IN ({marks})", ids
            ).fetchall()
        return [_row_to_item(r) for r in rows]

    def _index(self, item: KnowledgeItem) -> None:
        if self._db.fts5_enabled:
            self._db.conn.execute(
                "INSERT INTO knowledge_fts (knowledge_id, title, body, scope) VALUES (?, ?, ?, ?)",
                (item.id, item.title, item.body, " ".join(item.scope)),
            )

    def _unindex(self, item_id: str) -> None:
        if self._db.fts5_enabled:
            self._db.conn.execute("DELETE FROM knowledge_fts WHERE knowledge_id = ?", (item_id,))
