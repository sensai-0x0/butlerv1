"""Per-turn supervision types: mirror of shared/schemas/runtime/Supervision.schema.json (ADR-0021, ADR-0022)."""

from __future__ import annotations

from typing import Annotated, Any, Literal

from pydantic import BaseModel, ConfigDict, Field

from butler_runtime.api.base import WireModel

MemoryTier = Literal["working", "episodic", "semantic", "procedural"]
SearchableMemoryTier = Literal["episodic", "semantic", "procedural"]
SupervisionLevel = Literal["none", "reflect", "card"]
Confidence = Literal["low", "medium", "high"]
MissingKind = Literal["none", "personal_context", "past_event", "procedure", "external_fact", "clarification"]
CitationCoverage = Literal["none", "partial", "full"]
CardStatus = Literal["ok", "skipped", "invalid", "timeout", "error", "host_rejected"]
LessonOutcome = Literal["none", "not_offered", "queued", "duplicate", "denied", "dropped_sensitive"]
LessonKind = Literal["lesson", "decision", "fact"]

ShortText = Annotated[str, Field(min_length=1, max_length=200)]
SourceIndex = Annotated[int, Field(ge=1, le=20)]
BUNDLE_VERSION_PATTERN = r"^[0-9a-f]{64}$"
BundleVersion = Annotated[str, Field(pattern=BUNDLE_VERSION_PATTERN)]
Count = Annotated[int, Field(ge=0, le=20)]


class CardBasis(WireModel):
    source_index: SourceIndex | None = None
    memory_tier: MemoryTier


class ReasoningCard(WireModel):
    based_on: tuple[CardBasis, ...] = Field(max_length=8)
    assumptions: tuple[ShortText, ...] = Field(max_length=3)
    confidence: Confidence
    open_questions: tuple[ShortText, ...] = Field(max_length=3)
    next_step: ShortText | None = None


class TiersReturned(WireModel):
    episodic: Count | None = None
    semantic: Count | None = None
    procedural: Count | None = None


class TurnReflection(WireModel):
    """Enums, integers and booleans only: safe for telemetry and for the Supervisor."""

    v: Literal[1] = 1
    memory_tiers_queried: tuple[SearchableMemoryTier, ...] = Field(max_length=3)
    memory_tiers_returned: TiersReturned
    memory_tiers_cited: tuple[MemoryTier, ...] = Field(max_length=4)
    confidence: Confidence | None = None
    missing: tuple[MissingKind, ...] = Field(max_length=3)
    citation_coverage: CitationCoverage
    card_status: CardStatus
    lesson_outcome: LessonOutcome


class _SnakeModel(BaseModel):
    """Model-facing output uses snake_case keys, like the other responseSchemas."""

    model_config = ConfigDict(frozen=True, extra="forbid")


class CardLesson(_SnakeModel):
    kind: LessonKind
    text: str = Field(min_length=1, max_length=500)
    cited: tuple[SourceIndex, ...] = Field(max_length=5)


class ReflectionCardOutput(_SnakeModel):
    cited: tuple[SourceIndex, ...] = Field(max_length=8)
    used_conversation: bool
    assumptions: tuple[ShortText, ...] = Field(max_length=3)
    confidence: Confidence
    open_questions: tuple[ShortText, ...] = Field(max_length=3)
    next_step: ShortText | None = None
    missing: tuple[MissingKind, ...] = Field(max_length=3)
    lesson: CardLesson | None = None


class LessonProposal(WireModel):
    kind: LessonKind
    text: str = Field(min_length=1, max_length=500)
    source_refs: tuple[Annotated[str, Field(min_length=1, max_length=256)], ...] = Field(max_length=5)

    def to_arguments(self) -> dict[str, Any]:
        return self.to_wire()
