"""Versioning: content hashing and supersession chains for knowledge keys."""

from __future__ import annotations

import hashlib
from collections.abc import Sequence

from ..domain.knowledge import KnowledgeItem


def content_hash(title: str, body: str, scope: Sequence[str]) -> str:
    digest = hashlib.sha256()
    for part in (title.strip(), body.strip(), "\n".join(sorted(scope))):
        digest.update(part.encode("utf-8"))
        digest.update(b"\x00")
    return digest.hexdigest()[:16]


def next_version(history: Sequence[KnowledgeItem]) -> int:
    return max((item.version for item in history), default=0) + 1


def active_item(history: Sequence[KnowledgeItem]) -> KnowledgeItem | None:
    active = [item for item in history if item.is_active]
    if len(active) > 1:
        raise ValueError(f"Invariant violated: {len(active)} active versions for key {active[0].key!r}")
    return active[0] if active else None


def lineage(history: Sequence[KnowledgeItem]) -> list[KnowledgeItem]:
    """Versions of one key, oldest first."""
    return sorted(history, key=lambda item: item.version)
