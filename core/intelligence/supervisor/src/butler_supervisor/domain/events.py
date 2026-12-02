"""SupervisorEvent (tasks P2.1, P2.2): a versioned envelope with one shape-only payload per event type.

Payloads hold only enums, bounded integers, booleans, hashes and pattern-bound ids: no message text, answers,
snippets, paths, URLs, tool arguments or credentials (DATA-CLASSIFICATION.md). There are no floats, so Swift
and Python produce identical canonical JSON for `payload_hash`.
"""

from __future__ import annotations

from typing import Annotated, Literal

from pydantic import Field, model_validator

from butler_supervisor.domain.primitives import (
    ActorType,
    Domain,
    DottedName,
    Id,
    ModelId,
    ModelTier,
    ProfileName,
    PromptVersion,
    ProviderName,
    SearchableMemoryTier,
    Sensitivity,
    Sha256,
    Slug,
    StrictModel,
    Timestamp,
    VersionId,
    Workspace,
    sha256_hex,
)

Count = Annotated[int, Field(ge=0, le=1_000_000_000)]
Small = Annotated[int, Field(ge=0, le=20)]


class ModelCallPayload(StrictModel):
    method: Literal["generate", "stream"]
    profile: ProfileName
    provider: ProviderName | None = None
    model: ModelId | None = None
    model_tier: ModelTier | None = None
    prompt_version: PromptVersion | None = None
    bundle_version: Sha256 | None = None
    tool_rounds: Annotated[int, Field(ge=0, le=8)]
    source_count: Small
    context_ref_count: Annotated[int, Field(ge=0, le=64)]
    input_tokens: Count
    output_tokens: Count
    cost_micros_usd: Count | None = None
    latency_ms: Count
    first_event_ms: Count | None = None
    outcome: Literal["ok", "cancelled", "timeout", "stale", "error"]
    error_code: Slug | None = None


class TiersReturned(StrictModel):
    episodic: Small | None = None
    semantic: Small | None = None
    procedural: Small | None = None


MemoryTierAny = Literal["working", "episodic", "semantic", "procedural"]
MissingKind = Literal["none", "personal_context", "past_event", "procedure", "external_fact", "clarification"]


class TurnReflectionPayload(StrictModel):
    """Snake-case mirror of the runtime's TurnReflection (shared/schemas/runtime/Supervision.schema.json)."""

    profile: ProfileName
    model_tier: ModelTier | None = None
    prompt_version: PromptVersion | None = None
    bundle_version: Sha256 | None = None
    memory_tiers_queried: tuple[SearchableMemoryTier, ...] = Field(max_length=3)
    memory_tiers_returned: TiersReturned
    memory_tiers_cited: tuple[MemoryTierAny, ...] = Field(max_length=4)
    confidence: Literal["low", "medium", "high"] | None = None
    missing: tuple[MissingKind, ...] = Field(max_length=3)
    citation_coverage: Literal["none", "partial", "full"]
    card_status: Literal["ok", "skipped", "invalid", "timeout", "error", "host_rejected"]
    lesson_outcome: Literal["none", "not_offered", "queued", "duplicate", "denied", "dropped_sensitive"]


class UserCorrectionPayload(StrictModel):
    kind: Literal["retry", "larger_model", "stop", "edit_question"]
    profile: ProfileName
    model_tier: ModelTier | None = None
    bundle_version: Sha256 | None = None


class LessonDecidedPayload(StrictModel):
    decision: Literal["approved", "edited_approved", "declined", "deleted"]
    kind: Literal["lesson", "decision", "fact"]
    text_length: Annotated[int, Field(ge=1, le=500)]


class GoalDecidedPayload(StrictModel):
    decision: Literal["approved", "declined"]
    step_count: Annotated[int, Field(ge=0, le=32)]


class MemorySearchPayload(StrictModel):
    origin: Literal["context", "tool"]
    tiers_requested: tuple[SearchableMemoryTier, ...] = Field(max_length=3)
    returned: TiersReturned
    sensitive_dropped: Small


class ToolProposalPayload(StrictModel):
    tool: DottedName
    status: Literal["executed", "awaiting_approval", "denied", "deduplicated", "not_allowed", "invalid_arguments",
                    "no_executor"]


class EvalRunPayload(StrictModel):
    suite: Slug
    provider: Literal["fake", "cloud"]
    score_bp: Annotated[int, Field(ge=0, le=10_000, description="Score in basis points (0..10000).")]
    cases: Count
    passed: bool
    dataset_version: Sha256


ApprovalClassName = Literal["bundle.low", "bundle.routing", "bundle.prompt_select", "memory.lifecycle", "repo"]


class ApprovalDecidedPayload(StrictModel):
    proposal_id: Id
    proposal_version: Annotated[int, Field(ge=1)]
    decision: Literal["approved", "rejected", "changes_requested"]
    approval_class: ApprovalClassName


class DeploymentRecordedPayload(StrictModel):
    deployment_id: Id
    proposal_id: Id | None = None
    action: Literal["promote", "rollback"]
    trigger: Literal["approval", "guardrail", "manual"]
    bundle_version: Sha256
    previous_bundle_version: Sha256 | None = None


ObjectRefType = Literal["session", "turn", "conversation", "lesson", "goal"]


class ObjectRef(StrictModel):
    """An identity only Butler.app knows (hashed with an installation key), used as a process-mining case.

    Identities derivable from the payload (profile, model, bundle, prompt, proposal, deployment, suite, tool) are
    added by the process-log projector and are not repeated here.
    """

    object_type: ObjectRefType
    object_id: Id


class _EventEnvelope(StrictModel):
    event_id: Id
    schema_version: Literal["1"] = "1"
    occurred_at: Timestamp
    recorded_at: Timestamp
    actor_type: ActorType
    actor_id: Id
    subject_type: Slug | None = None
    subject_id: Id | None = None
    domain: Domain
    workspace_id: Workspace
    correlation_id: Id
    causation_id: Id | None = None
    source_version: VersionId | None = None
    sensitivity: Sensitivity
    objects: tuple[ObjectRef, ...] = Field(default=(), max_length=8)
    payload_hash: Sha256

    @model_validator(mode="after")
    def _payload_hash_matches(self) -> _EventEnvelope:
        if len({(o.object_type, o.object_id) for o in self.objects}) != len(self.objects):
            raise ValueError("objects must be unique")
        expected = sha256_hex(self.payload.model_dump(mode="json", exclude_none=True))  # type: ignore[attr-defined]
        if self.payload_hash != expected:
            raise ValueError("payload_hash does not match the canonical payload")
        return self


class ModelCallEvent(_EventEnvelope):
    event_type: Literal["model.call"]
    payload: ModelCallPayload


class TurnReflectionEvent(_EventEnvelope):
    event_type: Literal["turn.reflection"]
    payload: TurnReflectionPayload


class UserCorrectionEvent(_EventEnvelope):
    event_type: Literal["user.correction"]
    payload: UserCorrectionPayload


class LessonDecidedEvent(_EventEnvelope):
    event_type: Literal["lesson.decided"]
    payload: LessonDecidedPayload


class GoalDecidedEvent(_EventEnvelope):
    event_type: Literal["goal.decided"]
    payload: GoalDecidedPayload


class MemorySearchEvent(_EventEnvelope):
    event_type: Literal["memory.search"]
    payload: MemorySearchPayload


class ToolProposalEvent(_EventEnvelope):
    event_type: Literal["tool.proposal"]
    payload: ToolProposalPayload


class EvalRunEvent(_EventEnvelope):
    event_type: Literal["eval.run"]
    payload: EvalRunPayload


class ApprovalDecidedEvent(_EventEnvelope):
    event_type: Literal["approval.decided"]
    payload: ApprovalDecidedPayload


class DeploymentRecordedEvent(_EventEnvelope):
    event_type: Literal["deployment.recorded"]
    payload: DeploymentRecordedPayload


SupervisorEvent = Annotated[
    ModelCallEvent | TurnReflectionEvent | UserCorrectionEvent | LessonDecidedEvent | GoalDecidedEvent
    | MemorySearchEvent | ToolProposalEvent | EvalRunEvent | ApprovalDecidedEvent | DeploymentRecordedEvent,
    Field(discriminator="event_type"),
]

EVENT_TYPES: tuple[str, ...] = (
    "model.call", "turn.reflection", "user.correction", "lesson.decided", "goal.decided", "memory.search",
    "tool.proposal", "eval.run", "approval.decided", "deployment.recorded",
)


def payload_hash(payload: StrictModel) -> str:
    """The canonical payload hash producers must set (unset optional fields omitted)."""
    return sha256_hex(payload.model_dump(mode="json", exclude_none=True))
