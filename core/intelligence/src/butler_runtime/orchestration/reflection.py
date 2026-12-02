"""Shape-only turn reflection (ADR-0008): enums and counts derived deterministically, never caller text."""

from __future__ import annotations

import re

from butler_runtime.api.supervision import (
    CardStatus,
    LessonOutcome,
    MemoryTier,
    ReasoningCard,
    ReflectionCardOutput,
    TiersReturned,
    TurnReflection,
)
from butler_runtime.runtime.context_builder import ContextPackage, tier_of

_MARKER = re.compile(r"\[(\d{1,2})\]")


def cited_indices(answer: str | None, source_count: int) -> tuple[int, ...]:
    """Distinct [n] markers in the answer that point at a real source, in first-seen order."""
    found = (int(m) for m in _MARKER.findall(answer or ""))
    return tuple(dict.fromkeys(i for i in found if 1 <= i <= source_count))


def coverage(answer: str | None, context: ContextPackage) -> str:
    if not context.items:
        return "none"
    cited = cited_indices(answer, len(context.items))
    if not cited:
        return "none"
    return "full" if len(cited) == len(context.items) else "partial"


def _cited_tiers(answer: str | None, context: ContextPackage, card: ReasoningCard | None) -> tuple[MemoryTier, ...]:
    if card is not None:
        return tuple(dict.fromkeys(b.memory_tier for b in card.based_on))
    return tuple(dict.fromkeys(tier_of(context.items[i - 1])
                               for i in cited_indices(answer, len(context.items))))


def build(answer: str | None, context: ContextPackage, *, card: ReasoningCard | None,
          output: ReflectionCardOutput | None, card_status: CardStatus,
          lesson_outcome: LessonOutcome) -> TurnReflection:
    returned = context.tiers_returned or {}
    missing = tuple(dict.fromkeys(m for m in (output.missing if output else ()) if m != "none"))
    return TurnReflection(
        memory_tiers_queried=context.tiers_queried,
        memory_tiers_returned=TiersReturned(**{t: n for t, n in returned.items() if t in TiersReturned.model_fields}),
        memory_tiers_cited=_cited_tiers(answer, context, card),
        confidence=output.confidence if output else None,
        missing=missing or (("none",) if output else ()),
        citation_coverage=coverage(answer, context),
        card_status=card_status,
        lesson_outcome=lesson_outcome,
    )
