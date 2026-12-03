"""Supervisor memory loops (fast, session, phase): periodicity and the memory lifecycle. Pure domain rules."""

from __future__ import annotations

import pytest

from butler_supervisor.domain.lifecycle import (
    FINDING_TO_LIFECYCLE,
    GOVERNED,
    SEARCH_EXCLUDED,
    MemoryLifecycle,
    can_move,
    default_lifecycle,
    lifecycle_for_finding,
)
from butler_supervisor.domain.loops import DAY_US, LOOPS, PHASE_PERIOD_US, MemoryLoop, due_loops
from butler_supervisor.domain.memory import MemoryType

NOW = 1_000 * DAY_US
L = MemoryLifecycle


def _due(**kwargs: object) -> dict[MemoryLoop, object]:
    return {d.loop: d for d in due_loops(NOW, **kwargs)}  # type: ignore[arg-type]


def test_each_loop_knows_its_period() -> None:
    assert [spec.loop for spec in LOOPS.values()] == [MemoryLoop.FAST, MemoryLoop.SESSION, MemoryLoop.PHASE]
    assert LOOPS[MemoryLoop.FAST].period_us == 0  # every prune
    assert LOOPS[MemoryLoop.SESSION].period_us is None  # event-driven: a session ended
    assert LOOPS[MemoryLoop.PHASE].period_us == PHASE_PERIOD_US == 7 * DAY_US
    assert all(spec.cadence and spec.writes for spec in LOOPS.values())


def test_fast_runs_every_prune_and_the_others_only_when_due() -> None:
    due = _due(last_runs={}, ended_sessions=0, anchor_us=NOW - DAY_US)
    assert due[MemoryLoop.FAST].due and due[MemoryLoop.FAST].next_due_us == NOW
    assert not due[MemoryLoop.SESSION].due and "no session ended" in due[MemoryLoop.SESSION].reason
    phase = due[MemoryLoop.PHASE]
    assert not phase.due and phase.next_due_us == NOW - DAY_US + PHASE_PERIOD_US


def test_session_is_due_when_a_session_ended() -> None:
    due = _due(last_runs={MemoryLoop.SESSION: NOW - DAY_US}, ended_sessions=2, anchor_us=NOW)
    assert due[MemoryLoop.SESSION].due and "2 session(s) ended" in due[MemoryLoop.SESSION].reason


def test_phase_is_due_after_its_period_or_at_a_milestone() -> None:
    overdue = _due(last_runs={MemoryLoop.PHASE: NOW - PHASE_PERIOD_US}, ended_sessions=0, anchor_us=0)
    assert overdue[MemoryLoop.PHASE].due and overdue[MemoryLoop.PHASE].next_due_us == NOW
    milestone = _due(last_runs={MemoryLoop.PHASE: NOW - DAY_US}, ended_sessions=0, anchor_us=0, milestone=True)
    assert milestone[MemoryLoop.PHASE].due and "milestone" in milestone[MemoryLoop.PHASE].reason


def test_a_clock_behind_the_last_run_never_runs_the_phase_loop() -> None:
    due = _due(last_runs={MemoryLoop.PHASE: NOW + DAY_US}, ended_sessions=0, anchor_us=0)
    assert not due[MemoryLoop.PHASE].due


def test_finding_statuses_map_to_memory_lifecycle_as_agreed() -> None:
    assert FINDING_TO_LIFECYCLE == {
        "identified": L.OPEN,
        "investigating": L.INVESTIGATING,
        "substantiated": L.SUPPORTED,
        "disputed": L.REFUTED,
        "superseded": L.SUPERSEDED,
    }
    assert lifecycle_for_finding("resolved") is None  # retired through a proposal, never edited
    with pytest.raises(ValueError, match="unknown finding status"):
        lifecycle_for_finding("closed")


def test_lifecycle_moves_and_governance() -> None:
    assert can_move(MemoryType.HYPOTHESIS, L.OPEN, L.SUPPORTED)
    assert can_move(MemoryType.HYPOTHESIS, L.REFUTED, L.INVESTIGATING)
    assert not can_move(MemoryType.HYPOTHESIS, L.EXPIRED, L.OPEN)  # terminal
    assert not can_move(MemoryType.HYPOTHESIS, L.OPEN, L.PROMOTED)  # promote only what is supported
    assert can_move(MemoryType.HYPOTHESIS, L.SUPPORTED, L.PROMOTED)
    assert not can_move(MemoryType.SEMANTIC, L.ACTIVE, L.SUPPORTED)  # hypothesis states are for hypotheses
    assert can_move(MemoryType.SEMANTIC, L.ACTIVE, L.RETIRED)
    assert can_move(MemoryType.HYPOTHESIS, L.SUPPORTED, L.RETIRED)  # its finding was resolved; governed
    assert can_move(MemoryType.HYPOTHESIS, L.SUPPORTED, L.INVESTIGATING)  # a resolved pattern fired again
    assert {L.PROMOTED, L.REJECTED, L.RETIRED} <= GOVERNED
    assert {L.REFUTED, L.REJECTED, L.EXPIRED, L.RETIRED, L.SUPERSEDED} <= SEARCH_EXCLUDED


def test_default_lifecycle_by_type() -> None:
    assert default_lifecycle(MemoryType.HYPOTHESIS) is L.OPEN
    assert default_lifecycle(MemoryType.EPISODIC) is L.ACTIVE
