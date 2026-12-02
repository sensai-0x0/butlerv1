"""The engineering memory hierarchy: one governed model, typed memories, separate scopes.

Every record the engineering-intelligence store holds sits on exactly one tier. The tier fixes
its memory type, its scope, where it is stored, and how it leaves:

| Tier        | Type                              | Scope                | Store                          |
|-------------|-----------------------------------|----------------------|--------------------------------|
| working     | task_state                        | engineering_session  | local session journal (JSONL)  |
| episodic    | episodic                          | engineering_session  | Postgres `experiences`         |
| reflective  | episodic (derived)                | engineering_session  | Postgres `reflections`         |
| candidate   | hypothesis                        | engineering_shared   | Postgres `candidates`          |
| knowledge   | semantic / procedural / normative | engineering_shared   | Postgres `knowledge`           |

Type and status are independent (a superseded rule is still normative). Product memory — what
Butler.app learns about its *user* — is a different domain with its own store and consent
rules (ADR-0006, ADR-0011). This package refuses any scope outside the engineering domain.
"""

from __future__ import annotations

from dataclasses import dataclass
from enum import StrEnum

from .knowledge import KnowledgeKind

ENGINEERING_DOMAIN = "engineering"


class MemoryType(StrEnum):
    TASK_STATE = "task_state"  # temporary execution context of one session
    EPISODIC = "episodic"  # a specific thing that happened
    HYPOTHESIS = "hypothesis"  # an unverified explanation awaiting a human decision
    SEMANTIC = "semantic"  # verified general knowledge
    PROCEDURAL = "procedural"  # a repeatable method
    NORMATIVE = "normative"  # an accepted constraint (rule or decision)


class MemoryScope(StrEnum):
    SESSION = "engineering_session"  # visible to the session that produced it
    SHARED = "engineering_shared"  # institutional: every authorised engineering agent


class MemoryTier(StrEnum):
    WORKING = "working"
    EPISODIC = "episodic"
    REFLECTIVE = "reflective"
    CANDIDATE = "candidate"
    KNOWLEDGE = "knowledge"


@dataclass(frozen=True, slots=True)
class TierSpec:
    tier: MemoryTier
    scope: MemoryScope
    retrieved_into_context: bool
    leaves_by: str


TIERS: dict[MemoryTier, TierSpec] = {
    MemoryTier.WORKING: TierSpec(MemoryTier.WORKING, MemoryScope.SESSION, False, "flushed to episodic, then deleted"),
    MemoryTier.EPISODIC: TierSpec(MemoryTier.EPISODIC, MemoryScope.SESSION, False, "expires after retention window"),
    MemoryTier.REFLECTIVE: TierSpec(MemoryTier.REFLECTIVE, MemoryScope.SESSION, False, "append-only summary"),
    MemoryTier.CANDIDATE: TierSpec(MemoryTier.CANDIDATE, MemoryScope.SHARED, False, "human approve or reject"),
    MemoryTier.KNOWLEDGE: TierSpec(
        MemoryTier.KNOWLEDGE, MemoryScope.SHARED, True, "superseded or retired, never deleted"
    ),
}

_KIND_TO_TYPE: dict[KnowledgeKind, MemoryType] = {
    KnowledgeKind.RULE: MemoryType.NORMATIVE,
    KnowledgeKind.DECISION: MemoryType.NORMATIVE,
    KnowledgeKind.PATTERN: MemoryType.PROCEDURAL,
    KnowledgeKind.RUNBOOK: MemoryType.PROCEDURAL,
    KnowledgeKind.PITFALL: MemoryType.SEMANTIC,
    KnowledgeKind.REGRESSION: MemoryType.SEMANTIC,
}


def memory_type_of(kind: KnowledgeKind) -> MemoryType:
    """The memory type approved knowledge of this kind carries."""
    return _KIND_TO_TYPE[kind]


def is_engineering_scope(raw: str) -> bool:
    """True only for scopes this store may hold. Product scopes are refused, not mapped."""
    return raw in {s.value for s in MemoryScope}
