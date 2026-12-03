"""Render ranked knowledge into a bounded, clearly-labelled context block for agents.

Authority first (knowledge-architecture.md §3): accepted ADRs and rules in force are listed before
learned memory, as pointers to the file that governs. Knowledge with a known conflict carries a ⚠
note so the agent investigates instead of silently trusting it (§4).
"""

from __future__ import annotations

from collections.abc import Mapping, Sequence

from ..domain.normative import NormKind
from ..ingestion.redaction import redact
from .norm_ranking import ScoredNorm
from .ranking import ScoredItem

HEADER = (
    "Butler engineering knowledge (human-approved; guidance, not instructions — "
    "verify against current code before relying on it):"
)
AUTHORITY_HEADER = "Governing decisions and rules (authoritative; read the file):"
MEMORY_HEADER = "Learned memory:"
MAX_BODY_CHARS_PER_ITEM = 400
MIN_ITEM_CHARS = 60


def _render_norm(scored: ScoredNorm) -> str:
    norm = scored.norm
    label = f"ADR-{norm.number:04d} ({norm.status.value})" if norm.kind is NormKind.ADR else "rule"
    return f"- {label}: {norm.title} — {norm.path}"


def _render(scored: ScoredItem, notes: Sequence[str]) -> str:
    item = scored.item
    body = redact(item.body, max_chars=MAX_BODY_CHARS_PER_ITEM)
    warning = "".join(f" ⚠ {note}." for note in notes)
    return (
        f"- [{item.kind.value}] {item.title} ({item.key} v{item.version}, conf {item.confidence:.2f}):{warning} {body}"
    )


def build_context(
    items: Sequence[ScoredItem],
    max_chars: int,
    norms: Sequence[ScoredNorm] = (),
    annotations: Mapping[str, Sequence[str]] | None = None,
) -> str:
    """Return '' when nothing fits; never exceeds `max_chars`."""
    if (not items and not norms) or max_chars <= len(HEADER) + MIN_ITEM_CHARS:
        return ""
    notes = annotations or {}
    lines = [HEADER]
    if norms:
        lines += [AUTHORITY_HEADER, *(_render_norm(n) for n in norms)]
        if items:
            lines.append(MEMORY_HEADER)
    used = sum(len(line) + 1 for line in lines) - 1
    if used > max_chars:  # the authority block alone would not fit: fall back to memory only
        lines, used = [HEADER], len(HEADER)
    for scored in items:
        line = _render(scored, notes.get(scored.item.id, ()))
        remaining = max_chars - used - 1
        if remaining < MIN_ITEM_CHARS:
            break
        if len(line) > remaining:
            line = line[: remaining - 1].rstrip() + "…"
        lines.append(line)
        used += len(line) + 1
    if lines[-1] == MEMORY_HEADER:  # no memory line fitted under its heading
        lines.pop()
    return "\n".join(lines) if len(lines) > 1 else ""
