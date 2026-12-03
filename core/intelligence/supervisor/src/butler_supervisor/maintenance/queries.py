"""Shape-only lookups the loops need: ids from the indexed columns, never the sealed bodies."""

from __future__ import annotations

from sqlalchemy import select

from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES


def ids(store: Store, table_name: str, key: str) -> list[str]:
    table = TABLES[table_name]
    with store.engine.connect() as connection:
        return list(connection.execute(select(table.c[key]).distinct().order_by(table.c[key])).scalars())


def session_reflections_since(store: Store, since_us: int | None) -> list[str]:
    """Session-scoped reflections first written after `since_us` (one per ended session, from S5)."""
    table = TABLES["reflections"]
    query = select(table.c.reflection_id).where(table.c.scope == "session", table.c.revision == 1)
    if since_us is not None:
        query = query.where(table.c.created_at_us > since_us)
    with store.engine.connect() as connection:
        return list(connection.execute(query.order_by(table.c.created_at_us, table.c.reflection_id)).scalars())


def memory_from_source(store: Store, record_type: str, record_id: str) -> list[str]:
    table = TABLES["supervisor_memory"]
    query = (select(table.c.memory_id).distinct()
             .where(table.c.source_record_type == record_type, table.c.source_record_id == record_id)
             .order_by(table.c.memory_id))
    with store.engine.connect() as connection:
        return list(connection.execute(query).scalars())


def latest_memory(store: Store, records: RecordStore) -> list[tuple[SupervisorMemoryRecord, int]]:
    """Every memory row at its latest revision, with that revision number."""
    found = []
    for memory_id in ids(store, "supervisor_memory", "memory_id"):
        history = records.history(SupervisorMemoryRecord, memory_id)
        if history:
            found.append((history[-1], len(history)))
    return found
