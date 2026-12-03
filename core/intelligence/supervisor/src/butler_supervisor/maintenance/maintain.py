"""The prune cycle: governed retention, then every memory loop that is due (domain/loops.py).

Each loop's run, skip or failure is written to `loop_runs` and audited, with the reason and the next due time, so
the store itself records how each loop's period played out. A failing loop is recorded by exception class only
(never its message, which could carry content) and the remaining loops still run. Loops are idempotent, so a
partial run is finished by the next one.
"""

from __future__ import annotations

from collections.abc import Callable, Mapping
from dataclasses import dataclass, field
from typing import Any

from sqlalchemy import func, select

from butler_supervisor.domain.loops import LoopDue, MemoryLoop, due_loops
from butler_supervisor.storage.clock import Clock, system_clock
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.loop_runs import LoopRunRecord, LoopRuns
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.retention import purge_events
from butler_supervisor.storage.schema import TABLES

RETENTION_DAYS = 180  # charter: events 180 days


@dataclass(frozen=True)
class MemAgentHost:
    """What the mem_agent needs to call a model: Butler.app's host call, the policy and the current mode."""

    host_call: Callable[[str, dict[str, Any]], dict[str, Any]]
    policy: Any  # application.policy.SupervisorPolicy
    mode: str


@dataclass(frozen=True)
class LoopContext:
    store: Store
    clock: Clock
    now_us: int
    run_id: str
    records: RecordStore
    links: MemoryLinks
    since_us: int | None  # this loop's last completed run, if any
    host: MemAgentHost | None = None  # None (CLI, dev): no model calls; the deterministic work still runs


LoopFn = Callable[[LoopContext], Mapping[str, int]]


@dataclass(frozen=True)
class MaintenanceReport:
    started_at_us: int
    purged_events: int
    purged_dead_letters: int
    runs: tuple[LoopRunRecord, ...] = field(default_factory=tuple)

    def summary(self) -> dict[str, object]:
        return {
            "purged": {"events": self.purged_events, "dead_letters": self.purged_dead_letters},
            "loops": [{"loop": r.loop.value, "status": r.status, "reason": r.reason, "counts": dict(r.counts),
                       "next_due_us": r.next_due_us} for r in self.runs],
        }


def ended_sessions_since(store: Store, since_us: int | None) -> int:
    """Sessions whose reflection appeared since `since_us`: the session loop's trigger (one S5 reflection each)."""
    table = TABLES["reflections"]
    query = select(func.count()).select_from(table).where(table.c.scope == "session", table.c.revision == 1)
    if since_us is not None:
        query = query.where(table.c.created_at_us > since_us)
    with store.engine.connect() as connection:
        return connection.execute(query).scalar_one()


def _anchor(runs: LoopRuns, now_us: int) -> int:
    """The first prune ever: the phase loop's period counts from here until it has run once."""
    first = runs.first_started()
    return now_us if first is None else first


def _default_loops() -> dict[MemoryLoop, LoopFn]:
    from butler_supervisor.maintenance.loops import LOOP_FUNCTIONS

    return dict(LOOP_FUNCTIONS)


def _run(store: Store, clock: Clock, due: LoopDue, fn: LoopFn, since_us: int | None,
         host: MemAgentHost | None = None) -> LoopRunRecord:
    started = clock()
    record = LoopRunRecord(loop=due.loop, status="completed", reason=due.reason, started_at_us=started,
                           finished_at_us=started)
    context = LoopContext(store=store, clock=clock, now_us=started, run_id=record.run_id,
                          records=RecordStore(store, clock), links=MemoryLinks(store, clock), since_us=since_us,
                          host=host)
    try:
        counts = dict(fn(context))
    except Exception as error:  # recorded, never re-raised: one loop's fault must not stop the prune
        return LoopRunRecord(loop=due.loop, status="failed", reason=type(error).__name__, started_at_us=started,
                             finished_at_us=clock(), next_due_us=due.next_due_us, run_id=record.run_id)
    return LoopRunRecord(loop=due.loop, status="completed", reason=due.reason, started_at_us=started,
                         finished_at_us=clock(), counts=counts, next_due_us=None, run_id=record.run_id)


def maintain(
    store: Store,
    *,
    clock: Clock = system_clock,
    retention_days: int = RETENTION_DAYS,
    milestone: bool = False,
    loops: Mapping[MemoryLoop, LoopFn] | None = None,
    host: MemAgentHost | None = None,
) -> MaintenanceReport:
    """One prune. With `host`, the phase epoch also runs the mem_agent (model calls through Butler.app)."""
    functions = _default_loops() if loops is None else loops
    now_us = clock()
    purged = purge_events(store, retention_days, clock)
    runs = LoopRuns(store, clock)
    last = runs.last_completed()
    plan = due_loops(now_us, last_runs=last, ended_sessions=ended_sessions_since(store, last.get(MemoryLoop.SESSION)),
                     anchor_us=_anchor(runs, now_us), milestone=milestone)
    recorded: list[LoopRunRecord] = []
    for due in plan:
        fn = functions.get(due.loop)
        if due.due and fn is not None:
            record = _run(store, clock, due, fn, last.get(due.loop), host)
        else:
            reason = due.reason if fn is not None else "no loop function installed"
            record = LoopRunRecord(loop=due.loop, status="skipped", reason=reason, started_at_us=now_us,
                                   finished_at_us=now_us, next_due_us=due.next_due_us)
        runs.add(record)
        recorded.append(record)
    return MaintenanceReport(now_us, purged.events, purged.dead_letters, tuple(recorded))


def loop_overview(store: Store) -> dict[str, object]:
    """Read-only: each loop's next due time from its latest record, plus the recent runs."""
    recent = LoopRuns(store).recent()
    latest: dict[str, LoopRunRecord] = {}
    for run in recent:  # newest first
        latest.setdefault(run.loop.value, run)
    return {
        "next_due_us": {loop.value: (latest[loop.value].next_due_us if loop.value in latest else None)
                        for loop in MemoryLoop},
        "recent": [{"loop": r.loop.value, "status": r.status, "reason": r.reason, "started_at_us": r.started_at_us,
                    "counts": dict(r.counts), "next_due_us": r.next_due_us} for r in recent],
    }
