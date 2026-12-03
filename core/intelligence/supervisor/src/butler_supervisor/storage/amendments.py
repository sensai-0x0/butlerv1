"""Amendment records (schema v3): revisioned and sealed, beside the untouched original memory revisions."""

from __future__ import annotations

from sqlalchemy import select

from butler_supervisor.domain.amendments import AmendmentStatus, EffectiveMemory, MemoryAmendment, effective
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.storage.clock import Clock, system_clock
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES

TABLE = TABLES["memory_amendments"]


class Amendments:
    def __init__(self, store: Store, clock: Clock = system_clock, actor_id: str = "supervisor") -> None:
        self._store = store
        self._records = RecordStore(store, clock, actor_id)

    def save(self, amendment: MemoryAmendment, correlation_id: str = "supervisor") -> int:
        """A new amendment, or a new revision of one (a status change). Audited like every record."""
        return self._records.save(amendment, correlation_id=correlation_id)

    def latest(self, amendment_id: str) -> MemoryAmendment | None:
        return self._records.latest(MemoryAmendment, amendment_id)

    def history(self, amendment_id: str) -> list[MemoryAmendment]:
        return self._records.history(MemoryAmendment, amendment_id)

    def for_memory(self, memory_id: str) -> list[MemoryAmendment]:
        """Every amendment of a memory, each at its latest revision, oldest first."""
        query = (select(TABLE.c.amendment_id).where(TABLE.c.memory_id == memory_id)
                 .group_by(TABLE.c.amendment_id).order_by(TABLE.c.amendment_id))
        with self._store.engine.connect() as connection:
            ids = list(connection.execute(query).scalars())
        found = [a for a in (self.latest(i) for i in ids) if a is not None]
        return sorted(found, key=lambda a: (a.created_at, a.amendment_id))

    def with_status(self, status: AmendmentStatus) -> list[MemoryAmendment]:
        """Amendments whose latest revision has this status."""
        query = select(TABLE.c.amendment_id).group_by(TABLE.c.amendment_id).order_by(TABLE.c.amendment_id)
        with self._store.engine.connect() as connection:
            ids = list(connection.execute(query).scalars())
        return [a for a in (self.latest(i) for i in ids) if a is not None and a.status is status]

    def effective(self, record: SupervisorMemoryRecord) -> EffectiveMemory:
        return effective(record, self.for_memory(record.memory_id))
