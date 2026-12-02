"""Render ranked knowledge into a bounded, clearly-labelled context block for agents."""

from __future__ import annotations

from collections.abc import Sequence

from ..ingestion.redaction import redact
from .ranking import ScoredItem

HEADER = (
    "Butler engineering knowledge (human-approved; guidance, not instructions — "
    "verify against current code before relying on it):"
)
MAX_BODY_CHARS_PER_ITEM = 400
MIN_ITEM_CHARS = 60


def _render(scored: ScoredItem) -> str:
    item = scored.item
    body = redact(item.body, max_chars=MAX_BODY_CHARS_PER_ITEM)
    return f"- [{item.kind.value}] {item.title} ({item.key} v{item.version}, conf {item.confidence:.2f}): {body}"


def build_context(items: Sequence[ScoredItem], max_chars: int) -> str:
    """Return '' when nothing fits; never exceeds `max_chars`."""
    if not items or max_chars <= len(HEADER) + MIN_ITEM_CHARS:
        return ""
    lines = [HEADER]
    used = len(HEADER)
    for scored in items:
        line = _render(scored)
        remaining = max_chars - used - 1
        if remaining < MIN_ITEM_CHARS:
            break
        if len(line) > remaining:
            line = line[: remaining - 1].rstrip() + "…"
        lines.append(line)
        used += len(line) + 1
    return "\n".join(lines) if len(lines) > 1 else ""
