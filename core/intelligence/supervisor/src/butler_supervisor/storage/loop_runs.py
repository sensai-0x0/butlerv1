"""The permanent record of every memory-loop run or skip (schema v2), audited with it.

Skipped runs are kept too: together with each run's next due time they show how each loop's period played out.
"""

from __future__ import annotations

import json
import uuid
from collections.abc import Mapping
from dataclasses import dataclass, field

from sqlalchemy import Connection, func, insert, select

from butler_supervisor.domain.loops import MemoryLoop
from butler_supervisor.domain.primitives import ActorType, canonical_json, sha256_hex
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.clock import Clock, system_clock
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.schema import TABLES

TABLE = TABLES["loop_runs"]
RECENT = 20


@dataclass(frozen=True)
class LoopRunRecord:
    loop: MemoryLoop
    status: str  # completed | skipped | failed
    reason: str
    started_at_us: int
    finished_at_us: int
    counts: Mapping[str, int] = field(default_factory=dict)
    next_due_us: int | None = None
    run_id: str = field(default_factory=lambda: f"loop-{uuid.uuid4().hex}")


class LoopRuns:
    def __init__(self, store: Store, clock: Clock = system_clock) -> None:
        self._store = store
        self._audit = AuditLog(store, clock)

    def add(self, run: LoopRunRecord, correlation_id: str = "maintenance") -> None:
        with self._store.engine.begin() as connection:
            self.add_in(connection, run, correlation_id)

    def add_in(self, connection: Connection, run: LoopRunRecord, correlation_id: str = "maintenance") -> None:
        counts = canonical_json(dict(run.counts))
        connection.execute(insert(TABLE).values(
            run_id=run.run_id, workspace_id=self._store.workspace_id, loop=run.loop.value, status=run.status,
            reason=run.reason[:200], started_at_us=run.started_at_us, finished_at_us=run.finished_at_us,
            counts_json=counts, next_due_us=run.next_due_us))
        self._audit.append(connection, actor_id="supervisor", actor_type=ActorType.SUPERVISOR,
                           action=f"loop_runs.{run.status}", target_type="loop_runs", target_id=run.run_id,
                           correlation_id=correlation_id, reason=f"{run.loop.value}: {run.reason}"[:200],
                           after_hash=sha256_hex(counts))

    def last_completed(self) -> dict[MemoryLoop, int]:
        """Start time of each loop's latest completed run (skips and failures never count as a run)."""
        query = (select(TABLE.c.loop, func.max(TABLE.c.started_at_us))
                 .where(TABLE.c.status == "completed").group_by(TABLE.c.loop))
        with self._store.engine.connect() as connection:
            return {MemoryLoop(loop): started for loop, started in connection.execute(query)}

    def first_started(self) -> int | None:
        with self._store.engine.connect() as connection:
            return connection.execute(select(func.min(TABLE.c.started_at_us))).scalar()

    def recent(self, limit: int = RECENT) -> list[LoopRunRecord]:
        query = select(TABLE).order_by(TABLE.c.started_at_us.desc(), TABLE.c.run_id).limit(limit)
        with self._store.engine.connect() as connection:
            return [LoopRunRecord(loop=MemoryLoop(r.loop), status=r.status, reason=r.reason,
                                  started_at_us=r.started_at_us, finished_at_us=r.finished_at_us,
                                  counts=json.loads(r.counts_json), next_due_us=r.next_due_us, run_id=r.run_id)
                    for r in connection.execute(query)]
