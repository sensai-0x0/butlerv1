"""Shared helpers for domain types."""

from __future__ import annotations

import re
import uuid
from collections.abc import Iterable, Mapping
from datetime import UTC, datetime

Attributes = tuple[tuple[str, str], ...]
_SLUG_RE = re.compile(r"[^a-z0-9]+")


def new_id(prefix: str) -> str:
    return f"{prefix}_{uuid.uuid4().hex[:16]}"


def utc_now() -> datetime:
    return datetime.now(UTC)


def freeze_attributes(values: Mapping[str, object] | Iterable[tuple[str, object]] | None) -> Attributes:
    """Convert a mapping into a sorted tuple of string pairs so it is hashable and immutable."""
    if values is None:
        return ()
    items = values.items() if isinstance(values, Mapping) else values
    return tuple(sorted((str(k), str(v)) for k, v in items if v is not None))


def slug(text: str, max_len: int = 48) -> str:
    """Lowercase key fragment: runs of anything but [a-z0-9] become '-'. Never empty."""
    return _SLUG_RE.sub("-", text.lower()).strip("-")[:max_len].strip("-") or "unnamed"


def iso(ts: datetime) -> str:
    return ts.astimezone(UTC).isoformat(timespec="seconds")


def parse_iso(raw: str) -> datetime:
    parsed = datetime.fromisoformat(raw)
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=UTC)
