"""Read-only local copy of approved knowledge, so hooks can retrieve without a database driver.

Postgres stays the system of record. The CLI and flush worker export the active, approved
knowledge here after every change; hooks only read it. The file carries a digest of its items
and every item is re-validated on load. Anything wrong (missing, oversized, malformed, digest
mismatch, unknown format) fails closed: hooks inject nothing rather than unverified text.
"""

from __future__ import annotations

import hashlib
import json
import os
import tempfile
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path
from typing import Any

from ..domain._common import iso, parse_iso
from ..domain.knowledge import KnowledgeItem
from .codec import CodecError, knowledge_from_json, knowledge_to_json

FORMAT_VERSION = 1
MAX_SNAPSHOT_BYTES = 2_000_000
FILE_MODE = 0o600
DIR_MODE = 0o700


@dataclass(frozen=True, slots=True)
class KnowledgeSnapshot:
    items: tuple[KnowledgeItem, ...] = ()
    pending_candidates: int = 0
    generated_at: datetime | None = None
    error: str = ""

    @property
    def ok(self) -> bool:
        return not self.error

    @property
    def is_empty(self) -> bool:
        return not self.items


def _digest(items: list[dict[str, Any]]) -> str:
    canonical = json.dumps(items, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def write_snapshot(path: Path, items: Sequence[KnowledgeItem], pending_candidates: int, generated_at: datetime) -> int:
    """Atomically replace the snapshot with the active items. Returns how many were written."""
    active = sorted((i for i in items if i.is_active), key=lambda i: i.key)
    encoded = [knowledge_to_json(i) for i in active]
    doc = {
        "format": FORMAT_VERSION,
        "generated_at": iso(generated_at),
        "pending_candidates": int(pending_candidates),
        "digest": _digest(encoded),
        "items": encoded,
    }
    path.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(path.parent, DIR_MODE)
    fd, tmp = tempfile.mkstemp(prefix=".snapshot-", dir=path.parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(doc, fh, sort_keys=True)
        os.chmod(tmp, FILE_MODE)
        os.replace(tmp, path)
    except BaseException:
        Path(tmp).unlink(missing_ok=True)
        raise
    return len(active)


def _fail(reason: str) -> KnowledgeSnapshot:
    return KnowledgeSnapshot(error=reason)


def load_snapshot(path: Path) -> KnowledgeSnapshot:
    try:
        size = path.stat().st_size
    except FileNotFoundError:
        return _fail("no snapshot yet (run `butler-intel snapshot`)")
    if size > MAX_SNAPSHOT_BYTES:
        return _fail("snapshot exceeds size limit")
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        return _fail("snapshot unreadable")
    if not isinstance(doc, dict) or doc.get("format") != FORMAT_VERSION:
        return _fail("snapshot format not recognised")
    raw_items = doc.get("items")
    if not isinstance(raw_items, list) or _digest(raw_items) != doc.get("digest"):
        return _fail("snapshot digest mismatch")
    try:
        items = tuple(knowledge_from_json(d) for d in raw_items)
        generated = parse_iso(str(doc.get("generated_at")))
    except (CodecError, ValueError):
        return _fail("snapshot item failed validation")
    pending = doc.get("pending_candidates")
    return KnowledgeSnapshot(
        items=tuple(i for i in items if i.is_active),
        pending_candidates=pending if isinstance(pending, int) and pending >= 0 else 0,
        generated_at=generated,
    )
