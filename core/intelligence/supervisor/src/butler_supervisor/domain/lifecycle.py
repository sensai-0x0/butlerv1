"""Lifecycle of a Supervisor memory row, the same discipline as engineering memory's hypotheses.

Hypothesis rows move open → investigating → supported | refuted, and a person promotes or rejects them. Other
rows are active until superseded, retired or expired. Every move is a new revision; nothing is edited. Moves into
GOVERNED states, and any change to a promoted row, happen only by applying an approved `memory.lifecycle` proposal.
"""

from __future__ import annotations

from enum import StrEnum

HYPOTHESIS_TYPE = "hypothesis"  # MemoryType.HYPOTHESIS; compared by value so memory.py can import this module


class MemoryLifecycle(StrEnum):
    OPEN = "open"
    INVESTIGATING = "investigating"
    SUPPORTED = "supported"
    REFUTED = "refuted"
    PROMOTED = "promoted"
    REJECTED = "rejected"
    ACTIVE = "active"
    SUPERSEDED = "superseded"
    RETIRED = "retired"
    EXPIRED = "expired"


L = MemoryLifecycle
_ENDINGS = frozenset({L.SUPERSEDED, L.EXPIRED, L.RETIRED})  # retired: governed (e.g. its finding was resolved)
HYPOTHESIS_MOVES: dict[MemoryLifecycle, frozenset[MemoryLifecycle]] = {
    L.OPEN: frozenset({L.INVESTIGATING, L.SUPPORTED, L.REFUTED}) | _ENDINGS,
    L.INVESTIGATING: frozenset({L.SUPPORTED, L.REFUTED}) | _ENDINGS,
    L.SUPPORTED: frozenset({L.INVESTIGATING, L.REFUTED, L.PROMOTED, L.REJECTED}) | _ENDINGS,
    L.REFUTED: frozenset({L.INVESTIGATING, L.REJECTED}) | _ENDINGS,
    L.PROMOTED: frozenset({L.SUPERSEDED, L.RETIRED}),
}
RECORD_MOVES: dict[MemoryLifecycle, frozenset[MemoryLifecycle]] = {
    L.ACTIVE: frozenset({L.SUPERSEDED, L.RETIRED, L.EXPIRED}),
}
HYPOTHESIS_STATES = frozenset({L.OPEN, L.INVESTIGATING, L.SUPPORTED, L.REFUTED, L.PROMOTED, L.REJECTED}) | _ENDINGS
RECORD_STATES = frozenset({L.ACTIVE, L.SUPERSEDED, L.RETIRED, L.EXPIRED})
GOVERNED = frozenset({L.PROMOTED, L.REJECTED, L.RETIRED})
# Never retrieved. A promoted hypothesis is excluded because its semantic or procedural copy is what agents read.
SEARCH_EXCLUDED = frozenset({L.REFUTED, L.REJECTED, L.EXPIRED, L.RETIRED, L.SUPERSEDED, L.PROMOTED})

# Agreed with the S5 session: findings are diagnoses (frozen S1 contract); this maps them onto memory rows.
FINDING_TO_LIFECYCLE: dict[str, MemoryLifecycle] = {
    "identified": L.OPEN,
    "investigating": L.INVESTIGATING,
    "substantiated": L.SUPPORTED,
    "disputed": L.REFUTED,
    "superseded": L.SUPERSEDED,
}
_NO_DIRECT_MOVE = frozenset({"resolved"})  # a fixed finding: the phase loop proposes retirement instead


def lifecycle_for_finding(status: str) -> MemoryLifecycle | None:
    if status in _NO_DIRECT_MOVE:
        return None
    if status not in FINDING_TO_LIFECYCLE:
        raise ValueError(f"unknown finding status {status!r}")
    return FINDING_TO_LIFECYCLE[status]


def default_lifecycle(memory_type: str) -> MemoryLifecycle:
    return L.OPEN if memory_type == HYPOTHESIS_TYPE else L.ACTIVE


def allowed_states(memory_type: str) -> frozenset[MemoryLifecycle]:
    return HYPOTHESIS_STATES if memory_type == HYPOTHESIS_TYPE else RECORD_STATES


def can_move(memory_type: str, current: MemoryLifecycle, target: MemoryLifecycle) -> bool:
    moves = HYPOTHESIS_MOVES if memory_type == HYPOTHESIS_TYPE else RECORD_MOVES
    return target in moves.get(current, frozenset())


def needs_approval(current: MemoryLifecycle, target: MemoryLifecycle) -> bool:
    """A move a person must approve: into a governed state, or any change to promoted memory."""
    return target in GOVERNED or current is L.PROMOTED
