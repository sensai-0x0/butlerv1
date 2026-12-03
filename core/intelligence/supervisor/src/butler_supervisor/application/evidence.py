"""Deterministic preparation for reflection (S5): select a session's events and build a compact evidence bundle.

A session's events are those that name the session, plus host calls (memory searches, tool proposals) that joined
one of its turns. Everything here is shape-only already (ingestion refused anything else); the bundle the model
sees is bounded and every item carries the evidence id a claim must cite.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from datetime import datetime
from typing import Any

from sqlalchemy import text

from butler_supervisor.api.protocol import MAX_EVIDENCE_JSON_CHARS
from butler_supervisor.domain.primitives import EvidenceRef, canonical_json
from butler_supervisor.storage.clock import from_us
from butler_supervisor.storage.database import Store

MAX_EVENTS = 500  # what the deterministic checks read
MAX_BUNDLE_EVENTS = 56  # what the model sees (most recent); with up to 8 checks this fits a Reflection's 64
MAX_CHECKS = 8


@dataclass(frozen=True)
class EventView:
    event_id: str
    event_type: str
    occurred_at: datetime
    correlation_id: str
    causation_id: str | None
    payload_hash: str
    payload: dict[str, Any]

    @property
    def evidence_id(self) -> str:
        return event_evidence_id(self.event_id)

    def evidence(self) -> EvidenceRef:
        return EvidenceRef(evidence_id=self.evidence_id, source_type="event", source_id=self.event_id,
                           content_hash=self.payload_hash, observed_at=self.occurred_at)


def event_evidence_id(event_id: str) -> str:
    """Globally unique and short, so the model can cite it exactly."""
    return "ev-" + hashlib.sha256(event_id.encode()).hexdigest()[:20]


_SESSION_EVENTS = """
    WITH session_turns AS (
        SELECT DISTINCT json_extract(t.value, '$.object_id') AS turn_id
        FROM supervisor_events e, json_each(e.objects_json) s, json_each(e.objects_json) t
        WHERE json_extract(s.value, '$.object_type') = 'session' AND json_extract(s.value, '$.object_id') = :sid
          AND json_extract(t.value, '$.object_type') = 'turn')
    SELECT e.event_id, e.event_type, e.occurred_at_us, e.correlation_id, e.causation_id, e.payload_hash,
           e.payload_sealed
    FROM supervisor_events e
    WHERE e.occurred_at_us > :since AND EXISTS (
        SELECT 1 FROM json_each(e.objects_json) o
        WHERE (json_extract(o.value, '$.object_type') = 'session' AND json_extract(o.value, '$.object_id') = :sid)
           OR (json_extract(o.value, '$.object_type') = 'turn'
               AND json_extract(o.value, '$.object_id') IN (SELECT turn_id FROM session_turns)))
    ORDER BY e.occurred_at_us DESC, e.seq DESC
    LIMIT :limit
"""


def session_events(store: Store, session_id: str, *, since_us: int = 0, limit: int = MAX_EVENTS) -> list[EventView]:
    """A session's events, oldest first."""
    with store.engine.connect() as connection:
        rows = connection.execute(text(_SESSION_EVENTS), {"sid": session_id, "since": since_us,
                                                          "limit": limit}).all()
    views = [EventView(event_id=r.event_id, event_type=r.event_type, occurred_at=from_us(r.occurred_at_us),
                       correlation_id=r.correlation_id, causation_id=r.causation_id, payload_hash=r.payload_hash,
                       payload=json.loads(store.sealer.open(r.payload_sealed, f"supervisor_events:{r.event_id}")))
             for r in rows]
    return list(reversed(views))


@dataclass(frozen=True)
class EvidenceBundle:
    session_id: str
    events: tuple[EventView, ...]
    checks: tuple[dict[str, Any], ...] = ()
    prior_knowledge: tuple[dict[str, Any], ...] = ()

    def __post_init__(self) -> None:
        object.__setattr__(self, "events", tuple(self.events[-MAX_BUNDLE_EVENTS:]))
        object.__setattr__(self, "checks", tuple(self.checks[:MAX_CHECKS]))

    def evidence(self, extra: tuple[EvidenceRef, ...] = ()) -> tuple[EvidenceRef, ...]:
        """Everything a claim may cite: the checks' evidence first, then every event the model was shown."""
        return (*extra[:MAX_CHECKS], *(e.evidence() for e in self.events))

    def for_model(self) -> dict[str, Any]:
        """The untrusted-data bundle sent through host.model.generate; trimmed from the oldest event to fit."""
        events = list(self.events)
        while True:
            bundle = {
                "session": self.session_id,
                "events": [{"evidence_id": e.evidence_id, "type": e.event_type, "at": e.occurred_at.isoformat(),
                            "turn": e.correlation_id, "payload": e.payload} for e in events],
                "checks": list(self.checks),
                "prior_knowledge": list(self.prior_knowledge),
            }
            if len(canonical_json(bundle)) <= MAX_EVIDENCE_JSON_CHARS or not events:
                return bundle
            events = events[max(1, len(events) // 8):]
