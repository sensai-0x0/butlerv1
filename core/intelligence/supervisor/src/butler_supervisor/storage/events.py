"""Event ingestion (tasks P2.4, P2.5): idempotent, validated, sealed, and projected into the process log.

One batch is one transaction: an event is either fully stored (raw row + OCEL rows) or not at all. Anything that
fails validation, belongs to another workspace, or reuses an event id with a different payload is dead-lettered
(sealed) with a reason code, never silently dropped.
"""

from __future__ import annotations

import json
from collections.abc import Sequence
from dataclasses import dataclass
from typing import Any, Literal

from pydantic import TypeAdapter, ValidationError
from sqlalchemy import Connection, func, insert, select

from butler_supervisor.domain.events import SupervisorEvent
from butler_supervisor.domain.primitives import canonical_json, sha256_hex
from butler_supervisor.processlog import projector
from butler_supervisor.storage.clock import Clock, system_clock, to_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.schema import TABLES

DeadLetterReason = Literal["invalid_schema", "payload_hash_mismatch", "wrong_workspace", "conflicting_duplicate",
                           "not_an_object"]
_EVENTS = TypeAdapter(SupervisorEvent)


@dataclass(frozen=True)
class IngestResult:
    accepted: int = 0
    duplicates: int = 0
    dead_lettered: int = 0

    def __add__(self, other: IngestResult) -> IngestResult:
        return IngestResult(self.accepted + other.accepted, self.duplicates + other.duplicates,
                            self.dead_lettered + other.dead_lettered)


class EventStore:
    def __init__(self, store: Store, clock: Clock = system_clock) -> None:
        self._store = store
        self._clock = clock

    def ingest(self, raw_events: Sequence[Any]) -> IngestResult:
        """Validate, deduplicate, store and project a batch of raw event objects (decoded JSON)."""
        total = IngestResult()
        with self._store.engine.begin() as connection:
            for raw in raw_events:
                total = total + self._ingest_one(connection, raw)
        return total

    def _ingest_one(self, connection: Connection, raw: Any) -> IngestResult:
        if not isinstance(raw, dict):
            return self._dead_letter(connection, raw, "not_an_object")
        try:
            event = _EVENTS.validate_python(raw)
        except ValidationError as error:
            hash_problem = any("payload_hash" in str(e.get("msg", "")) for e in error.errors())
            return self._dead_letter(connection, raw, "payload_hash_mismatch" if hash_problem else "invalid_schema")
        if event.workspace_id != self._store.workspace_id:
            return self._dead_letter(connection, raw, "wrong_workspace")
        events = TABLES["supervisor_events"]
        existing = connection.execute(
            select(events.c.payload_hash).where(events.c.event_id == event.event_id)).scalar_one_or_none()
        if existing is not None:
            if existing == event.payload_hash:
                return IngestResult(duplicates=1)
            return self._dead_letter(connection, raw, "conflicting_duplicate")
        self._store_event(connection, event)
        return IngestResult(accepted=1)

    def _store_event(self, connection: Connection, event: Any) -> None:
        projection = projector.project(event)
        payload = canonical_json(event.payload.model_dump(mode="json", exclude_none=True)).encode("utf-8")
        connection.execute(insert(TABLES["supervisor_events"]).values(
            event_id=event.event_id, event_type=event.event_type, activity=projection.activity.name,
            schema_version=event.schema_version, occurred_at_us=to_us(event.occurred_at),
            recorded_at_us=to_us(event.recorded_at), ingested_at_us=self._clock(),
            actor_type=event.actor_type.value, actor_id=event.actor_id, subject_type=event.subject_type,
            subject_id=event.subject_id, domain=event.domain.value, workspace_id=event.workspace_id,
            correlation_id=event.correlation_id, causation_id=event.causation_id,
            source_version=event.source_version, sensitivity=event.sensitivity.value,
            payload_hash=event.payload_hash,
            payload_sealed=self._store.sealer.seal(payload, f"supervisor_events:{event.event_id}"),
            objects_json=canonical_json([o.model_dump(mode="json") for o in event.objects]),
        ))
        projector.write(connection, projection)

    def _dead_letter(self, connection: Connection, raw: Any, reason: DeadLetterReason) -> IngestResult:
        body = json.dumps(raw, sort_keys=True, default=str).encode("utf-8")
        raw_hash = sha256_hex(body.decode("utf-8"))
        table = TABLES["dead_letters"]
        connection.execute(insert(table).prefix_with("OR IGNORE").values(
            received_at_us=self._clock(), reason_code=reason, raw_hash=raw_hash,
            raw_sealed=self._store.sealer.seal(body, f"dead_letters:{raw_hash}")))
        return IngestResult(dead_lettered=1)

    def payload(self, event_id: str) -> dict[str, Any]:
        """Open a stored payload (authenticated against its row and checked against its hash)."""
        events = TABLES["supervisor_events"]
        with self._store.engine.connect() as connection:
            sealed, expected = connection.execute(
                select(events.c.payload_sealed, events.c.payload_hash).where(events.c.event_id == event_id)).one()
        payload = json.loads(self._store.sealer.open(sealed, f"supervisor_events:{event_id}"))
        if sha256_hex(payload) != expected:
            raise ValueError("stored payload does not match its hash")
        return payload

    def counts(self) -> dict[str, int]:
        with self._store.engine.connect() as connection:
            return {name: connection.execute(select(func.count()).select_from(TABLES[name])).scalar_one()
                    for name in ("supervisor_events", "dead_letters", "ocel_event", "ocel_object")}
