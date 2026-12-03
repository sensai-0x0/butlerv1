"""Typed links between Supervisor records (schema v2). Append-only; each new link is audited with it."""

from __future__ import annotations

from sqlalchemy import Connection, insert, or_, select

from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType
from butler_supervisor.domain.primitives import ActorType
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.clock import Clock, system_clock
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.schema import TABLES

TABLE = TABLES["memory_links"]


def _link(row) -> MemoryLink:
    return MemoryLink(relation=LinkRelation(row.relation), source_type=NodeType(row.source_type),
                      source_id=row.source_id, target_type=NodeType(row.target_type), target_id=row.target_id)


class MemoryLinks:
    def __init__(self, store: Store, clock: Clock = system_clock, actor_id: str = "supervisor") -> None:
        self._store = store
        self._clock = clock
        self._audit = AuditLog(store, clock)
        self._actor = actor_id

    def add(self, link: MemoryLink, loop_run_id: str | None = None, correlation_id: str = "supervisor") -> bool:
        """Record a link once; returns False when the same link already exists."""
        with self._store.engine.begin() as connection:
            return self.add_in(connection, link, loop_run_id, correlation_id)

    def add_in(self, connection: Connection, link: MemoryLink, loop_run_id: str | None = None,
               correlation_id: str = "supervisor") -> bool:
        exists = connection.execute(select(TABLE.c.link_id).where(TABLE.c.link_id == link.link_id)).first()
        if exists:
            return False
        connection.execute(insert(TABLE).values(
            link_id=link.link_id, workspace_id=self._store.workspace_id, relation=link.relation.value,
            source_type=link.source_type.value, source_id=link.source_id, target_type=link.target_type.value,
            target_id=link.target_id, created_at_us=self._clock(), loop_run_id=loop_run_id))
        self._audit.append(connection, actor_id=self._actor, actor_type=ActorType.SUPERVISOR,
                           action="memory_links.created", target_type="memory_links", target_id=link.link_id,
                           correlation_id=correlation_id)
        return True

    def from_node(self, node_type: NodeType, node_id: str) -> list[MemoryLink]:
        return self._select(TABLE.c.source_type == node_type.value, TABLE.c.source_id == node_id)

    def to_node(self, node_type: NodeType, node_id: str) -> list[MemoryLink]:
        return self._select(TABLE.c.target_type == node_type.value, TABLE.c.target_id == node_id)

    def touching(self, node_type: NodeType, node_id: str) -> list[MemoryLink]:
        return self._select(or_(
            (TABLE.c.source_type == node_type.value) & (TABLE.c.source_id == node_id),
            (TABLE.c.target_type == node_type.value) & (TABLE.c.target_id == node_id)))

    def all(self) -> list[MemoryLink]:
        return self._select()

    def _select(self, *where) -> list[MemoryLink]:
        with self._store.engine.connect() as connection:
            rows = connection.execute(select(TABLE).where(*where).order_by(TABLE.c.created_at_us, TABLE.c.link_id))
            return [_link(r) for r in rows]
