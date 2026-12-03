"""The Supervisor's three memory loops and their periodicity. Pure: times are integer microseconds (store clock).

- fast:    every prune. New findings become hypothesis memory; finding status moves its lifecycle.
- session: when a session has ended since its last run. That session's evidence supports or refutes hypotheses.
- phase:   every PHASE_PERIOD_US, or at a milestone. Expires overdue hypotheses, finds duplicates and
           contradictions, and drafts memory.lifecycle proposals for a person to approve.

A prune runs only the loops that are due and reports the rest with when they are next due.
"""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass
from enum import StrEnum

DAY_US = 86_400 * 1_000_000
PHASE_PERIOD_US = 7 * DAY_US


class MemoryLoop(StrEnum):
    FAST = "fast"
    SESSION = "session"
    PHASE = "phase"


@dataclass(frozen=True, slots=True)
class LoopSpec:
    loop: MemoryLoop
    cadence: str
    period_us: int | None  # 0: every prune; None: event-driven
    reads: tuple[str, ...]
    writes: tuple[str, ...]


LOOPS: dict[MemoryLoop, LoopSpec] = {
    MemoryLoop.FAST: LoopSpec(MemoryLoop.FAST, "every prune", 0, ("findings",), ("supervisor_memory", "memory_links")),
    MemoryLoop.SESSION: LoopSpec(
        MemoryLoop.SESSION, "once per ended session", None,
        ("reflections", "findings", "evidence_records"), ("supervisor_memory", "memory_links"),
    ),
    MemoryLoop.PHASE: LoopSpec(
        MemoryLoop.PHASE, "every 7 days or at a milestone", PHASE_PERIOD_US,
        ("supervisor_memory", "memory_links"), ("supervisor_memory", "improvement_proposals"),
    ),
}


@dataclass(frozen=True, slots=True)
class LoopDue:
    loop: MemoryLoop
    due: bool
    reason: str
    next_due_us: int | None  # None: waits for an event (a session ending)


def _phase(now_us: int, last_us: int | None, anchor_us: int, milestone: bool) -> LoopDue:
    start = anchor_us if last_us is None else last_us
    next_due = start + PHASE_PERIOD_US
    if milestone and (last_us is None or now_us >= last_us):
        return LoopDue(MemoryLoop.PHASE, True, "a milestone was reached", now_us)
    if now_us >= next_due:
        return LoopDue(MemoryLoop.PHASE, True, "its 7-day period has passed", now_us)
    return LoopDue(MemoryLoop.PHASE, False, "its 7-day period has not passed", next_due)


def due_loops(
    now_us: int,
    *,
    last_runs: Mapping[MemoryLoop, int],
    ended_sessions: int,
    anchor_us: int,
    milestone: bool = False,
) -> tuple[LoopDue, ...]:
    """`ended_sessions`: sessions ended since the session loop last ran. `anchor_us`: when the store was created,
    used until the phase loop has run once."""
    fast = LoopDue(MemoryLoop.FAST, True, "runs every prune", now_us)
    if ended_sessions > 0:
        session = LoopDue(MemoryLoop.SESSION, True, f"{ended_sessions} session(s) ended", now_us)
    else:
        session = LoopDue(MemoryLoop.SESSION, False, "no session ended since its last run", None)
    return fast, session, _phase(now_us, last_runs.get(MemoryLoop.PHASE), anchor_us, milestone)
