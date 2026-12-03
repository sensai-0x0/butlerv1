"""When a session is due a reflection (S5, P8.1). Never per event: on session end (Butler.app asks) or when a
session has gathered enough failure signals since its last reflection (reported back from ingest)."""

from __future__ import annotations

from collections.abc import Sequence
from typing import Any

from butler_supervisor.application.detectors import DETECTORS
from butler_supervisor.application.evidence import EventView, session_events
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.reflect import Reflector
from butler_supervisor.storage.clock import Clock, system_clock, to_us
from butler_supervisor.storage.database import Store

FAILURE_THRESHOLD = 3
MAX_DUE = 10


def is_failure(event: EventView) -> bool:
    return any(d.event_type == event.event_type and d.matches(event.payload) for d in DETECTORS)


def sessions_in(raw_events: Sequence[Any]) -> list[str]:
    """Session references named by a batch (raw, as received; invalid ones were dead-lettered anyway)."""
    seen: dict[str, None] = {}
    for raw in raw_events:
        for obj in (raw.get("objects") or []) if isinstance(raw, dict) else []:
            if isinstance(obj, dict) and obj.get("object_type") == "session" and isinstance(obj.get("object_id"), str):
                seen.setdefault(obj["object_id"])
    return list(seen)


def due_sessions(store: Store, raw_events: Sequence[Any], policy: SupervisorPolicy, mode: str,
                 clock: Clock = system_clock) -> tuple[str, ...]:
    if not policy.allows(mode, "write_reflections"):
        return ()
    reflector = Reflector(store, policy, mode, None, clock)
    due = []
    for session_id in sessions_in(raw_events)[:50]:
        last = reflector.last_reflection(session_id)
        since = last[1] if last else 0
        if last and clock() - last[1] < policy.reflection_min_interval_minutes * 60_000_000:
            continue
        failures = sum(1 for e in session_events(store, session_id, since_us=since) if is_failure(e)
                       and to_us(e.occurred_at) > since)
        if failures >= FAILURE_THRESHOLD:
            due.append(session_id)
        if len(due) == MAX_DUE:
            break
    return tuple(due)
