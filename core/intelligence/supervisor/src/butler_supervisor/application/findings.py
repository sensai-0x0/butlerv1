"""The finding lifecycle (S5): fired checks become Findings, deduplicated by signature across sessions.

identified ─(supported by a second session)→ substantiated
resolved ─(fires again)→ investigating (a regression)
disputed and superseded are human or governance outcomes; they are never reopened here.

Every change is a new revision; nothing is updated in place.
"""

from __future__ import annotations

from datetime import datetime

from sqlalchemy import select

from butler_supervisor.application.detectors import CheckResult
from butler_supervisor.application.evidence import EventView
from butler_supervisor.domain.primitives import EpistemicStatus, EvidenceRef
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES

SUBSTANTIATE_AFTER_SESSIONS = 2
FROZEN = {"disputed", "superseded"}
MAX_EVENT_EVIDENCE = 8


def finding_id(signature: str) -> str:
    return "fnd-" + signature[:24]


def _confidence(sessions: int) -> float:
    return round(min(0.95, 0.4 + 0.15 * sessions), 2)


def _status(previous: str | None, sessions: int) -> str:
    if previous == "resolved":
        return "investigating"
    if sessions >= SUBSTANTIATE_AFTER_SESSIONS:
        return "substantiated"
    return previous or "identified"


class FindingBook:
    def __init__(self, store: Store, records: RecordStore) -> None:
        self._store = store
        self._records = records

    def existing(self, signature: str) -> Finding | None:
        table = TABLES["findings"]
        with self._store.engine.connect() as connection:
            found = connection.execute(select(table.c.finding_id).where(table.c.signature == signature)
                                       .order_by(table.c.created_at_us.desc()).limit(1)).scalar()
        return None if found is None else self._records.latest(Finding, found)

    def record(self, check: CheckResult, reflection_id: str, events: tuple[EventView, ...],
               versions: dict[str, str], now: datetime) -> Finding | None:
        """New revision of the finding for a fired check; None if it did not fire, is frozen or already counted."""
        if not check.fired:
            return None
        previous = self.existing(check.signature)
        if previous is not None and (previous.status in FROZEN or reflection_id in previous.supporting_reflections):
            return None
        hits = set(check.event_ids)
        event_evidence = tuple(e.evidence() for e in events if e.event_id in hits)[-MAX_EVENT_EVIDENCE:]
        support = ((*previous.supporting_reflections, reflection_id) if previous else (reflection_id,))[-64:]
        evidence = _merge(previous.evidence if previous else (), (check.evidence, *event_evidence))
        detector = check.detector
        finding = Finding(
            finding_id=finding_id(check.signature), workspace_id=self._store.workspace_id,
            category=detector.category, title=f"{detector.name.replace('_', ' ').capitalize()} in {detector.component}",
            description=f"{detector.description} Seen {check.count} of {check.total} times in the latest session; "
                        f"{len(support)} session(s) so far.",
            signature=check.signature, epistemic_status=EpistemicStatus.OBSERVED,
            confidence=_confidence(len(support)),
            confidence_rationale="Counted by a deterministic check over shape-only events; rises with each "
                                 "independent session that shows it.",
            evidence=evidence, supporting_reflections=support, affected_components=(detector.component,),
            inspected_versions=versions, first_observed_at=previous.first_observed_at if previous else now,
            last_observed_at=now, status=_status(previous.status if previous else None, len(support)))
        self._records.save(finding, correlation_id=reflection_id)
        return finding


def _merge(old: tuple[EvidenceRef, ...], new: tuple[EvidenceRef, ...]) -> tuple[EvidenceRef, ...]:
    """Newest evidence wins the 64 slots; each piece once."""
    seen: dict[str, EvidenceRef] = {}
    for ref in (*new, *reversed(old)):
        seen.setdefault(ref.evidence_id, ref)
    return tuple(seen.values())[:64]
