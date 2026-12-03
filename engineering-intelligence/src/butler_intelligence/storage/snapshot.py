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
from collections.abc import Mapping, Sequence
from dataclasses import dataclass, field
from datetime import datetime
from pathlib import Path
from typing import Any

from ..domain._common import iso, parse_iso
from ..domain.knowledge import KnowledgeItem
from ..domain.normative import NormKind, NormSource, NormStatus
from ..domain.task import MAX_NOTE_CHARS, MAX_TITLE_CHARS, OPEN, TASK_ID_RE, Task, TaskStatus
from .codec import CodecError, knowledge_from_json, knowledge_to_json

FORMAT_VERSION = 3  # 2: unfinished tasks; 3: authoritative norms and conflict annotations
MAX_NORMS = 400
MAX_NOTES_PER_ITEM = 5
MAX_ANNOTATION_CHARS = 200
MAX_OPEN_TASKS = 20
MAX_SNAPSHOT_BYTES = 2_000_000
FILE_MODE = 0o600
DIR_MODE = 0o700


@dataclass(frozen=True, slots=True)
class OpenTask:
    """An unfinished task as the hooks see it: enough to offer resuming it, nothing more."""

    id: str
    title: str
    status: TaskStatus
    checkpoint: str = ""
    owner: str = ""

    def __post_init__(self) -> None:
        if not TASK_ID_RE.match(self.id) or self.status not in OPEN:
            raise ValueError("not an unfinished task")
        if not self.title.strip() or len(self.title) > MAX_TITLE_CHARS or len(self.checkpoint) > MAX_NOTE_CHARS:
            raise ValueError("task text out of bounds")


def _task_json(t: Task) -> dict[str, str]:
    return {"id": t.id, "title": t.title, "status": t.status.value, "checkpoint": t.checkpoint, "owner": t.owner}


def _task_from_json(d: Any) -> OpenTask:
    if not isinstance(d, dict) or not all(isinstance(d.get(k), str) for k in ("id", "title", "status")):
        raise CodecError("task must have string id, title and status")
    return OpenTask(d["id"], d["title"], TaskStatus(d["status"]), str(d.get("checkpoint", "")), str(d.get("owner", "")))


def _norm_json(n: NormSource) -> dict[str, Any]:
    return {
        "id": n.id,
        "kind": n.kind.value,
        "number": n.number,
        "title": n.title,
        "path": n.path,
        "status": n.status.value,
        "scope": list(n.scope),
        "content_hash": n.content_hash,
    }


def _norm_from_json(d: Any) -> NormSource:
    if not isinstance(d, dict) or not all(isinstance(d.get(k), str) for k in ("id", "kind", "title", "path")):
        raise CodecError("norm must have string id, kind, title and path")
    number = d.get("number")
    if number is not None and (not isinstance(number, int) or isinstance(number, bool)):
        raise CodecError("norm number must be an integer")
    scope = d.get("scope", [])
    if not isinstance(scope, list) or not all(isinstance(x, str) for x in scope):
        raise CodecError("norm scope must be a list of strings")
    return NormSource(
        id=d["id"],
        kind=NormKind(d["kind"]),
        title=d["title"],
        path=d["path"],
        status=NormStatus(d["status"]),
        content_hash=str(d.get("content_hash", "")),
        number=number,
        scope=tuple(scope),
    )


def _notes_from_json(raw: Any) -> dict[str, tuple[str, ...]]:
    if not isinstance(raw, dict):
        raise CodecError("annotations must be an object")
    notes: dict[str, tuple[str, ...]] = {}
    for key, values in raw.items():
        if not isinstance(values, list) or not all(
            isinstance(v, str) and len(v) <= MAX_ANNOTATION_CHARS for v in values
        ):
            raise CodecError("annotations must be lists of short strings")
        notes[str(key)] = tuple(values[:MAX_NOTES_PER_ITEM])
    return notes


@dataclass(frozen=True, slots=True)
class KnowledgeSnapshot:
    items: tuple[KnowledgeItem, ...] = ()
    open_tasks: tuple[OpenTask, ...] = ()
    norms: tuple[NormSource, ...] = ()
    annotations: Mapping[str, tuple[str, ...]] = field(default_factory=dict)
    pending_candidates: int = 0
    generated_at: datetime | None = None
    error: str = ""

    @property
    def ok(self) -> bool:
        return not self.error

    @property
    def is_empty(self) -> bool:
        return not self.items and not self.norms


def _digest(
    items: list[dict[str, Any]],
    tasks: list[dict[str, Any]],
    norms: list[dict[str, Any]] | None = None,
    annotations: dict[str, Any] | None = None,
) -> str:
    body = {"items": items, "tasks": tasks, "norms": norms or [], "annotations": annotations or {}}
    canonical = json.dumps(body, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(canonical.encode("utf-8")).hexdigest()


def write_snapshot(
    path: Path,
    items: Sequence[KnowledgeItem],
    pending_candidates: int,
    generated_at: datetime,
    open_tasks: Sequence[Task] = (),
    norms: Sequence[NormSource] = (),
    annotations: Mapping[str, Sequence[str]] | None = None,
) -> int:
    """Atomically replace the snapshot with the active items and unfinished tasks. Returns the item count."""
    active = sorted((i for i in items if i.is_active), key=lambda i: i.key)
    encoded = [knowledge_to_json(i) for i in active]
    tasks = [_task_json(t) for t in open_tasks if t.is_open][:MAX_OPEN_TASKS]
    encoded_norms = [_norm_json(n) for n in norms][:MAX_NORMS]
    notes = {
        k: [v[:MAX_ANNOTATION_CHARS] for v in vs][:MAX_NOTES_PER_ITEM] for k, vs in (annotations or {}).items() if vs
    }
    doc = {
        "format": FORMAT_VERSION,
        "generated_at": iso(generated_at),
        "pending_candidates": int(pending_candidates),
        "digest": _digest(encoded, tasks, encoded_norms, notes),
        "items": encoded,
        "tasks": tasks,
        "norms": encoded_norms,
        "annotations": notes,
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
    raw_items, raw_tasks = doc.get("items"), doc.get("tasks")
    if not isinstance(raw_items, list) or not isinstance(raw_tasks, list):
        return _fail("snapshot digest mismatch")
    raw_norms, raw_notes = doc.get("norms", []), doc.get("annotations", {})
    if _digest(raw_items, raw_tasks, raw_norms, raw_notes) != doc.get("digest"):
        return _fail("snapshot digest mismatch")
    try:
        items = tuple(knowledge_from_json(d) for d in raw_items)
        tasks = tuple(_task_from_json(d) for d in raw_tasks[:MAX_OPEN_TASKS])
        if not isinstance(raw_norms, list):
            raise CodecError("norms must be a list")
        norms = tuple(_norm_from_json(d) for d in raw_norms[:MAX_NORMS])
        notes = _notes_from_json(raw_notes)
        generated = parse_iso(str(doc.get("generated_at")))
    except (CodecError, ValueError):
        return _fail("snapshot item failed validation")
    pending = doc.get("pending_candidates")
    return KnowledgeSnapshot(
        items=tuple(i for i in items if i.is_active),
        open_tasks=tasks,
        norms=norms,
        annotations=notes,
        pending_candidates=pending if isinstance(pending, int) and pending >= 0 else 0,
        generated_at=generated,
    )
