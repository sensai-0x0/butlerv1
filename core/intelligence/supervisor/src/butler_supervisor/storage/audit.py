"""Append-only, hash-chained audit log (task P1.5). Triggers forbid UPDATE and DELETE; `verify` proves the chain."""

from __future__ import annotations

import uuid
from dataclasses import dataclass

from pydantic import AwareDatetime, TypeAdapter
from sqlalchemy import Connection, insert, select

from butler_supervisor.domain.governance import AuditEvent, audit_entry_hash
from butler_supervisor.domain.primitives import ActorType
from butler_supervisor.storage.clock import Clock, from_us, system_clock
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.schema import TABLES

_TIME = TypeAdapter(AwareDatetime)  # the same serializer AuditEvent uses, so stored text == hashed text
COLUMNS = ("audit_id", "workspace_id", "sequence", "occurred_at", "actor_id", "actor_type", "action", "target_type",
           "target_id", "reason", "correlation_id", "outcome", "before_hash", "after_hash", "prev_hash", "entry_hash")


@dataclass(frozen=True)
class ChainReport:
    ok: bool
    entries: int
    first_bad_sequence: int | None = None


class AuditLog:
    def __init__(self, store: Store, clock: Clock = system_clock) -> None:
        self._store = store
        self._clock = clock

    def append(self, connection: Connection, *, actor_id: str, actor_type: ActorType, action: str, target_type: str,
               target_id: str, correlation_id: str, outcome: str = "success", reason: str = "",
               before_hash: str | None = None, after_hash: str | None = None) -> AuditEvent:
        """Append inside the caller's transaction, so the audited change and its entry commit together."""
        table = TABLES["audit_events"]
        last = connection.execute(
            select(table.c.sequence, table.c.entry_hash).order_by(table.c.sequence.desc()).limit(1)).first()
        fields = {
            "audit_id": f"aud-{uuid.uuid4().hex}", "workspace_id": self._store.workspace_id,
            "sequence": (last.sequence + 1) if last else 1,
            "occurred_at": _TIME.dump_python(from_us(self._clock()), mode="json"),
            "actor_id": actor_id, "actor_type": actor_type.value, "action": action, "target_type": target_type,
            "target_id": target_id, "reason": reason, "correlation_id": correlation_id, "outcome": outcome,
            "before_hash": before_hash, "after_hash": after_hash, "prev_hash": last.entry_hash if last else None,
        }
        entry = AuditEvent.model_validate(fields | {"entry_hash": audit_entry_hash(fields)})
        connection.execute(insert(table).values(**_row(entry)))
        return entry

    def verify(self) -> ChainReport:
        table = TABLES["audit_events"]
        with self._store.engine.connect() as connection:
            rows = connection.execute(select(*[table.c[c] for c in COLUMNS]).order_by(table.c.sequence)).mappings()
            previous: str | None = None
            count = 0
            for expected_sequence, row in enumerate(rows, start=1):
                count = expected_sequence
                data = dict(row)
                stored = data.pop("entry_hash")
                if (data["sequence"] != expected_sequence or data["prev_hash"] != previous
                        or audit_entry_hash(data) != stored):
                    return ChainReport(False, count, data["sequence"])
                previous = stored
        return ChainReport(True, count)


def _row(entry: AuditEvent) -> dict[str, object]:
    data = entry.model_dump(mode="json")
    return {c: data[c] for c in COLUMNS}

