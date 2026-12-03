"""Render unfinished tasks for the SessionStart hook, so interrupted work can be resumed (Phase 5)."""

from __future__ import annotations

from collections.abc import Sequence

from ..storage.snapshot import OpenTask

TASK_HEADER = "Unfinished tasks (resume with `butler-intel task resume <id>`, or abandon with a reason):"
MIN_LINE_CHARS = 40


def _line(t: OpenTask) -> str:
    checkpoint = f" — {t.checkpoint}" if t.checkpoint else ""
    owner = f" [{t.owner}]" if t.owner else ""
    return f"- [{t.status.value}] {t.title} ({t.id}){owner}{checkpoint}"


def build_task_context(tasks: Sequence[OpenTask], max_chars: int) -> str:
    """'' when there is nothing to resume or nothing fits; never exceeds max_chars."""
    if not tasks or max_chars <= len(TASK_HEADER) + MIN_LINE_CHARS:
        return ""
    lines = [TASK_HEADER]
    used = len(TASK_HEADER)
    for task in tasks:
        line = _line(task)
        remaining = max_chars - used - 1
        if remaining < MIN_LINE_CHARS:
            break
        if len(line) > remaining:
            line = line[: remaining - 1].rstrip() + "…"
        lines.append(line)
        used += len(line) + 1
    return "\n".join(lines)
