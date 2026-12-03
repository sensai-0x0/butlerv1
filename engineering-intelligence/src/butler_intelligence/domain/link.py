"""Typed relationships between memory records (butlers-memory.md: records are connected, not a pipeline).

Links join records by their stable references. Which memory types a relation may join is fixed here and
enforced again by a database trigger, so a link can never claim, for example, that an episode was
"promoted" into a fact.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime
from enum import StrEnum

from ._common import utc_now
from .memory import MemoryType

MAX_LINK_NOTE_CHARS = 200


class LinkRelation(StrEnum):
    EVIDENCE_FOR = "evidence_for"  # the source supports the target
    EVIDENCE_AGAINST = "evidence_against"  # the source contradicts the target
    DERIVED_FROM = "derived_from"  # the source was produced from the target (a summary, a proposal)
    PROMOTED_TO = "promoted_to"  # a hypothesis became durable knowledge after human approval
    SUPERSEDES = "supersedes"  # a newer version replaces an older one of the same type
    DEPENDS_ON = "depends_on"  # a procedure or task relies on another record
    PRODUCED = "produced"  # a task produced an episode


_KNOWLEDGE = frozenset({MemoryType.SEMANTIC, MemoryType.PROCEDURAL, MemoryType.NORMATIVE})
_CLAIMS = _KNOWLEDGE | {MemoryType.HYPOTHESIS}
_EVIDENCE = _KNOWLEDGE | {MemoryType.EPISODIC}

ALLOWED_PAIRS: dict[LinkRelation, frozenset[tuple[MemoryType, MemoryType]]] = {
    LinkRelation.EVIDENCE_FOR: frozenset((a, b) for a in _EVIDENCE for b in _CLAIMS),
    LinkRelation.EVIDENCE_AGAINST: frozenset((a, b) for a in _EVIDENCE for b in _CLAIMS),
    LinkRelation.DERIVED_FROM: frozenset(
        (a, b) for a in _CLAIMS for b in (MemoryType.EPISODIC, MemoryType.SEMANTIC, MemoryType.HYPOTHESIS)
    ),
    LinkRelation.PROMOTED_TO: frozenset((MemoryType.HYPOTHESIS, b) for b in _KNOWLEDGE),
    LinkRelation.SUPERSEDES: frozenset((t, t) for t in _CLAIMS),
    LinkRelation.DEPENDS_ON: frozenset(
        (a, b) for a in (MemoryType.PROCEDURAL, MemoryType.TASK_STATE) for b in (*_KNOWLEDGE, MemoryType.TASK_STATE)
    ),
    LinkRelation.PRODUCED: frozenset({(MemoryType.TASK_STATE, MemoryType.EPISODIC)}),
}


def link_allowed(relation: LinkRelation, source: MemoryType, target: MemoryType) -> bool:
    return (source, target) in ALLOWED_PAIRS[relation]


@dataclass(frozen=True, slots=True)
class MemoryLink:
    source_ref: str
    target_ref: str
    relation: LinkRelation
    note: str = ""
    created_at: datetime = field(default_factory=utc_now)

    def __post_init__(self) -> None:
        if not self.source_ref or not self.target_ref:
            raise ValueError("a link needs both a source and a target")
        if self.source_ref == self.target_ref:
            raise ValueError("a record cannot be linked to itself")
        if len(self.note) > MAX_LINK_NOTE_CHARS:
            raise ValueError(f"link note exceeds {MAX_LINK_NOTE_CHARS} chars")
