"""Hypothesis lifecycle (butlers-memory.md, type 5): what may move where, and the notes that record it.

    open (pending) ──► investigating ──► supported ──► promoted (approved)   ← a named person only
          │                  │  ▲             │
          │                  ▼  │             └──► rejected               ← a named person only
          │               refuted ──► rejected
          └──► promoted / rejected directly, by a named person

Investigation (investigate, support, refute, results, evidence) is open to agents. A refuted
hypothesis can never be promoted; it is rejected or investigated again.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime
from enum import StrEnum

from ._common import utc_now
from .candidate import CandidateStatus

S = CandidateStatus
MAX_NOTE_CHARS = 500

TRANSITIONS: dict[CandidateStatus, frozenset[CandidateStatus]] = {
    S.PENDING: frozenset({S.INVESTIGATING, S.APPROVED, S.REJECTED}),
    S.INVESTIGATING: frozenset({S.SUPPORTED, S.REFUTED, S.APPROVED, S.REJECTED}),
    S.SUPPORTED: frozenset({S.INVESTIGATING, S.APPROVED, S.REJECTED}),
    S.REFUTED: frozenset({S.INVESTIGATING, S.REJECTED}),
    S.APPROVED: frozenset(),
    S.REJECTED: frozenset(),
}
HUMAN_ONLY = frozenset({S.APPROVED, S.REJECTED})


def can_transition(current: CandidateStatus, target: CandidateStatus) -> bool:
    return target in TRANSITIONS[current]


class NoteKind(StrEnum):
    STATUS = "status"  # the hypothesis moved between statuses
    RESULT = "result"  # an experiment or evaluation outcome
    EVIDENCE = "evidence"  # a record was attached as evidence for or against


@dataclass(frozen=True, slots=True)
class HypothesisNote:
    hypothesis_id: str
    kind: NoteKind
    text: str
    recorded_by: str
    status_from: CandidateStatus | None = None
    status_to: CandidateStatus | None = None
    recorded_at: datetime = field(default_factory=utc_now)

    def __post_init__(self) -> None:
        if not self.text.strip():
            raise ValueError("a note needs text")
        if len(self.text) > MAX_NOTE_CHARS:
            raise ValueError(f"note exceeds {MAX_NOTE_CHARS} chars")
        if not self.recorded_by.strip():
            raise ValueError("a note needs an author")
