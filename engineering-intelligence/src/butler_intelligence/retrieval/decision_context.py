"""Render this session's decisions into a bounded block the prompt hook injects (fast loop)."""

from __future__ import annotations

from collections.abc import Sequence

from ..domain.decision import Decision, DecisionStatus

DECISION_HEADER = "Decisions this session (yours; stay consistent or reverse one explicitly):"
MIN_LINE_CHARS = 40


def _line(d: Decision) -> str:
    if d.status is DecisionStatus.REVERSED:
        return f"- [reversed] {d.text} — {d.reversal_reason}"
    reason = f": {d.reason}" if d.reason else ""
    return f"- [{d.status.value}] {d.text} ({d.id}){reason}"


def build_decision_context(decisions: Sequence[Decision], max_chars: int) -> str:
    """Newest first, so truncation drops the oldest. '' when nothing fits; never exceeds max_chars."""
    if not decisions or max_chars <= len(DECISION_HEADER) + MIN_LINE_CHARS:
        return ""
    lines = [DECISION_HEADER]
    used = len(DECISION_HEADER)
    for decision in reversed(decisions):
        line = _line(decision)
        remaining = max_chars - used - 1
        if remaining < MIN_LINE_CHARS:
            break
        if len(line) > remaining:
            line = line[: remaining - 1].rstrip() + "…"
        lines.append(line)
        used += len(line) + 1
    return "\n".join(lines)
