"""Fast loop: a structured decision the model made, and its later acknowledgement or reversal.

Decisions are never edited. Each change of status is a new DECISION experience that refers to the
original by `decision_id`; `fold_decisions` replays them into current state. Only short,
structured text is kept (never raw model output), so the no-transcript rule holds.
"""

from __future__ import annotations

from collections.abc import Iterable
from dataclasses import dataclass, field, replace
from datetime import datetime
from enum import StrEnum

from ._common import freeze_attributes, new_id, utc_now
from .experience import MAX_SUMMARY_CHARS, Experience, ExperienceKind

MAX_DECISION_CHARS = 140
MAX_REASON_CHARS = 200
MAX_ALTERNATIVES = 3
MAX_ALTERNATIVE_CHARS = 80
ALTERNATIVE_SEPARATOR = " | "
SOURCE = "decision"


class DecisionStatus(StrEnum):
    ACTIVE = "active"
    ACKNOWLEDGED = "acknowledged"
    REVERSED = "reversed"


@dataclass(frozen=True, slots=True)
class Decision:
    session_id: str
    text: str
    reason: str = ""
    alternatives: tuple[str, ...] = ()
    durable: bool = False
    status: DecisionStatus = DecisionStatus.ACTIVE
    reversal_reason: str = ""
    decided_at: datetime = field(default_factory=utc_now)
    evidence_ids: tuple[str, ...] = ()  # experience ids of every record about this decision
    id: str = field(default_factory=lambda: new_id("dec"))

    def __post_init__(self) -> None:
        if not self.text.strip():
            raise ValueError("decision text is required")
        if len(self.text) > MAX_DECISION_CHARS:
            raise ValueError(f"decision text exceeds {MAX_DECISION_CHARS} chars")
        if len(self.reason) > MAX_REASON_CHARS or len(self.reversal_reason) > MAX_REASON_CHARS:
            raise ValueError(f"a reason exceeds {MAX_REASON_CHARS} chars")
        if len(self.alternatives) > MAX_ALTERNATIVES:
            raise ValueError(f"at most {MAX_ALTERNATIVES} alternatives")
        if any(len(a) > MAX_ALTERNATIVE_CHARS or ALTERNATIVE_SEPARATOR.strip() in a for a in self.alternatives):
            raise ValueError(f"alternatives must be <= {MAX_ALTERNATIVE_CHARS} chars and contain no '|'")

    @property
    def is_live(self) -> bool:
        return self.status is not DecisionStatus.REVERSED

    def to_experience(self) -> Experience:
        attributes = freeze_attributes(
            {
                "decision_id": self.id,
                "decision": self.text,
                "reason": self.reason,
                "alternatives": ALTERNATIVE_SEPARATOR.join(self.alternatives),
                "durable": "true" if self.durable else "false",
                "status": DecisionStatus.ACTIVE.value,
            }
        )
        return Experience(
            session_id=self.session_id,
            kind=ExperienceKind.DECISION,
            summary=f"decided: {self.text}"[:MAX_SUMMARY_CHARS],
            source=SOURCE,
            attributes=attributes,
            occurred_at=self.decided_at,
        )


def status_update(decision: Decision, status: DecisionStatus, reason: str, at: datetime) -> Experience:
    """The record that moves `decision` to `status`. The original record is left untouched."""
    if status is DecisionStatus.ACTIVE:
        raise ValueError("a decision is active only when it is made")
    return Experience(
        session_id=decision.session_id,
        kind=ExperienceKind.DECISION,
        summary=f"{status.value}: {decision.text}"[:MAX_SUMMARY_CHARS],
        source=SOURCE,
        attributes=freeze_attributes({"decision_id": decision.id, "status": status.value, "reason": reason}),
        occurred_at=at,
    )


def _origin(e: Experience) -> Decision | None:
    try:
        alternatives = tuple(a for a in e.attr("alternatives").split(ALTERNATIVE_SEPARATOR) if a)
        return Decision(
            id=e.attr("decision_id"),
            session_id=e.session_id,
            text=e.attr("decision"),
            reason=e.attr("reason"),
            alternatives=alternatives,
            durable=e.attr("durable") == "true",
            decided_at=e.occurred_at,
            evidence_ids=(e.id,),
        )
    except ValueError:
        return None  # a malformed record is ignored, never trusted


def _apply(current: Decision, e: Experience) -> Decision:
    try:
        status = DecisionStatus(e.attr("status"))
    except ValueError:
        return current
    reversal = e.attr("reason") if status is DecisionStatus.REVERSED else current.reversal_reason
    return replace(current, status=status, reversal_reason=reversal, evidence_ids=(*current.evidence_ids, e.id))


def fold_decisions(experiences: Iterable[Experience]) -> list[Decision]:
    """Current state of every decision, in the order they were made."""
    decisions: dict[str, Decision] = {}
    for e in experiences:
        if e.kind is not ExperienceKind.DECISION or not e.attr("decision_id"):
            continue
        did = e.attr("decision_id")
        if e.attr("decision"):
            origin = _origin(e)
            if origin is not None and did not in decisions:
                decisions[did] = origin
        elif did in decisions and decisions[did].session_id == e.session_id:
            decisions[did] = _apply(decisions[did], e)
    return list(decisions.values())
