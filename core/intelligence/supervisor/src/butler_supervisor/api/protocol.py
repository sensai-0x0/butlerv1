"""Supervisor stdio protocol (ADR-0020): length-prefixed JSON frames, same framing as the runtime.

Butler.app → Supervisor: supervisor.* methods. Supervisor → Butler.app: host.* methods, which Butler.app
validates and may refuse. There is deliberately no method that approves or promotes anything.
"""

from __future__ import annotations

from typing import Annotated, Any, Literal

from pydantic import Field, field_validator, model_validator

from butler_supervisor.domain.events import SupervisorEvent
from butler_supervisor.domain.governance import ApprovalDecision, DeploymentRecord
from butler_supervisor.domain.primitives import (
    Id,
    ModelId,
    ModelTier,
    Sha256,
    Slug,
    StrictModel,
    VersionId,
    Workspace,
)
from butler_supervisor.domain.proposals import ExperimentRun, ImprovementProposal, ProposalStatus
from butler_supervisor.domain.reflections import Finding

PROTOCOL_VERSION = 1
MAX_EVIDENCE_JSON_CHARS = 65_536
BASE64_32_BYTES = r"^[A-Za-z0-9+/]{43}=$"

SupervisorMethod = Literal[
    "supervisor.hello", "supervisor.ingest", "supervisor.status", "supervisor.reflect", "supervisor.proposals.list",
    "supervisor.proposal.show", "supervisor.experiment.run", "supervisor.approval.record",
    "supervisor.deployment.record", "supervisor.memory.apply", "supervisor.bundle.get", "supervisor.maintain",
    "supervisor.shutdown",
    "host.model.generate", "host.approval.request", "host.rollback.request",
]
Mode = Literal["observe", "reflect", "experiment", "governed_improvement"]
ErrorCode = Literal["invalid_request", "unsupported_version", "not_allowed", "budget_exhausted", "store_error",
                    "not_found", "conflict", "internal"]


class ProtocolError(StrictModel):
    code: ErrorCode
    message: str = Field(min_length=1, max_length=500)
    retryable: bool = False


class SupervisorEnvelope(StrictModel):
    protocol_version: Literal[1]
    id: Id
    method: SupervisorMethod | None = None
    params: dict[str, Any] | None = None
    result: dict[str, Any] | None = None
    error: ProtocolError | None = None
    in_reply_to: Id | None = None

    @model_validator(mode="after")
    def _request_or_reply(self) -> SupervisorEnvelope:
        if self.method is not None:
            if self.params is None or self.result is not None or self.error is not None or self.in_reply_to:
                raise ValueError("a request has method and params only")
        elif self.in_reply_to is None or (self.result is None) == (self.error is None):
            raise ValueError("a reply has in_reply_to and exactly one of result or error")
        return self


# --- Butler.app → Supervisor -------------------------------------------------------------------------------


class HelloParams(StrictModel):
    protocol_version: Literal[1]
    host_version: VersionId
    workspace_id: Workspace
    mode: Mode
    policy_sha256: Sha256
    store_key_b64: Annotated[str, Field(pattern=BASE64_32_BYTES, description="AES-256 key for sealed evidence.")]
    approval_public_key_b64: Annotated[str, Field(pattern=BASE64_32_BYTES, description="Ed25519 public key.")]


class HelloResult(StrictModel):
    protocol_version: Literal[1]
    supervisor_version: VersionId
    store_revision: VersionId


class IngestParams(StrictModel):
    events: tuple[SupervisorEvent, ...] = Field(min_length=1, max_length=100)


class IngestResult(StrictModel):
    accepted: Annotated[int, Field(ge=0)]
    duplicates: Annotated[int, Field(ge=0)]
    dead_lettered: Annotated[int, Field(ge=0)]
    # Sessions that gathered enough failure signals since their last reflection; Butler.app asks for each (S5).
    reflect_due: tuple[Id, ...] = Field(default=(), max_length=10)


class StatusResult(StrictModel):
    mode: Mode
    store_ok: bool
    events: Annotated[int, Field(ge=0)]
    open_findings: Annotated[int, Field(ge=0)]
    open_proposals: Annotated[int, Field(ge=0)]
    supervise_calls_today: Annotated[int, Field(ge=0)]
    dead_letters: Annotated[int, Field(ge=0)] = 0
    max_ingest_lag_ms: Annotated[int, Field(ge=0)] = 0


class ReflectParams(StrictModel):
    scope: Literal["session"]
    scope_id: Id


class ReflectResult(StrictModel):
    reflection_id: Id | None = None
    deferred_reason: Literal["budget", "interval", "no_events", "mode"] | None = None

    @model_validator(mode="after")
    def _one(self) -> ReflectResult:
        if (self.reflection_id is None) == (self.deferred_reason is None):
            raise ValueError("either a reflection id or a deferred reason")
        return self


class ProposalsListParams(StrictModel):
    status: ProposalStatus | None = None


class ProposalSummary(StrictModel):
    proposal_id: Id
    version: Annotated[int, Field(ge=1)]
    title: str = Field(min_length=1, max_length=200)
    approval_class: Literal["bundle.low", "bundle.routing", "bundle.prompt_select", "memory.lifecycle", "repo"]
    status: ProposalStatus


class ProposalsListResult(StrictModel):
    proposals: tuple[ProposalSummary, ...] = Field(max_length=200)


class ProposalShowParams(StrictModel):
    proposal_id: Id


class ProposalShowResult(StrictModel):
    proposal: ImprovementProposal
    findings: tuple[Finding, ...] = Field(max_length=16)
    experiments: tuple[ExperimentRun, ...] = Field(max_length=16)


class ExperimentRunParams(StrictModel):
    proposal_id: Id


class ExperimentRunResult(StrictModel):
    experiment: ExperimentRun


class ApprovalRecordParams(StrictModel):
    approval: ApprovalDecision


class DeploymentRecordParams(StrictModel):
    deployment: DeploymentRecord


class GovernanceResult(StrictModel):
    """Where the proposal stands after a recorded approval or deployment (S7)."""

    proposal_id: Id | None = None
    status: ProposalStatus | None = None


class MemoryApplyParams(StrictModel):
    proposal_id: Id


class MemoryApplyResult(StrictModel):
    """Refusals (and \"already applied\") are results with a reason, not errors, so the sheet can show them."""

    proposal_id: Id
    applied: bool
    reason: str = Field(min_length=1, max_length=200)


class MaintainParams(StrictModel):
    """One prune (ADR-0027). `milestone` makes the phase epoch due now."""

    milestone: bool = False


class LoopRunResult(StrictModel):
    loop: Literal["fast", "session", "phase"]
    status: Literal["completed", "skipped", "failed"]
    reason: str = Field(min_length=1, max_length=200)
    counts: dict[Slug, Annotated[int, Field(ge=0)]] = Field(default_factory=dict, max_length=32)
    next_due_us: Annotated[int, Field(ge=0)] | None = None


class MaintainResult(StrictModel):
    """What the prune did: governed retention, then each loop's run or skip with its next due time."""

    purged_events: Annotated[int, Field(ge=0)]
    purged_dead_letters: Annotated[int, Field(ge=0)]
    loops: tuple[LoopRunResult, ...] = Field(max_length=3)


class BundleGetParams(StrictModel):
    bundle_version: Sha256


class BundleGetResult(StrictModel):
    """The exact canonical bytes; Butler.app re-hashes them and the runtime re-checks them before use."""

    bundle_version: Sha256
    canonical_b64: str = Field(min_length=4, max_length=1_000_000)


class Ok(StrictModel):
    ok: Literal[True] = True


# --- Supervisor → Butler.app ---------------------------------------------------------------------------------


class HostModelGenerateParams(StrictModel):
    """Butler.app runs this through the runtime under its own consent, routing and validation."""

    profile: Annotated[str, Field(pattern=r"^supervise\.[a-z_]{1,32}$")]
    evidence: dict[str, Any]
    response_schema: dict[str, Any]

    @field_validator("evidence")
    @classmethod
    def _bounded(cls, value: dict[str, Any]) -> dict[str, Any]:
        from butler_supervisor.domain.primitives import canonical_json

        if len(canonical_json(value)) > MAX_EVIDENCE_JSON_CHARS:
            raise ValueError("evidence bundle too large")
        return value


class HostModelGenerateResult(StrictModel):
    output: dict[str, Any]
    model: ModelId
    model_tier: ModelTier
    input_tokens: Annotated[int, Field(ge=0)]
    output_tokens: Annotated[int, Field(ge=0)]
    bundle_version: Sha256 | None = None  # behaviour bundles arrive in S6; until then the runtime has none


class HostApprovalRequestParams(StrictModel):
    proposal_id: Id
    proposal_version: Annotated[int, Field(ge=1)]


class HostApprovalRequestResult(StrictModel):
    status: Literal["shown", "refused"]


class HostRollbackRequestParams(StrictModel):
    deployment_id: Id
    metric: Literal["error_rate", "card_invalid_rate", "low_confidence_rate", "p95_first_event_ms", "retry_rate",
                    "cost_micros_per_turn"]
    observed: Annotated[float, Field(ge=0)]
    threshold: Annotated[float, Field(ge=0)]
    window_turns: Annotated[int, Field(ge=1, le=1000)]


class HostRollbackRequestResult(StrictModel):
    status: Literal["accepted", "refused"]


METHOD_MODELS: dict[str, tuple[type[StrictModel] | None, type[StrictModel]]] = {
    "supervisor.hello": (HelloParams, HelloResult),
    "supervisor.ingest": (IngestParams, IngestResult),
    "supervisor.status": (None, StatusResult),
    "supervisor.reflect": (ReflectParams, ReflectResult),
    "supervisor.proposals.list": (ProposalsListParams, ProposalsListResult),
    "supervisor.proposal.show": (ProposalShowParams, ProposalShowResult),
    "supervisor.experiment.run": (ExperimentRunParams, ExperimentRunResult),
    "supervisor.approval.record": (ApprovalRecordParams, GovernanceResult),
    "supervisor.deployment.record": (DeploymentRecordParams, GovernanceResult),
    "supervisor.memory.apply": (MemoryApplyParams, MemoryApplyResult),
    "supervisor.bundle.get": (BundleGetParams, BundleGetResult),
    "supervisor.maintain": (MaintainParams, MaintainResult),
    "supervisor.shutdown": (None, Ok),
    "host.model.generate": (HostModelGenerateParams, HostModelGenerateResult),
    "host.approval.request": (HostApprovalRequestParams, HostApprovalRequestResult),
    "host.rollback.request": (HostRollbackRequestParams, HostRollbackRequestResult),
}


def parse_params(method: str, params: dict[str, Any]) -> StrictModel | None:
    """Validate a request's params against its method; methods without params require `{}`."""
    model = METHOD_MODELS[method][0]
    if model is None:
        if params:
            raise ValueError(f"{method} takes no params")
        return None
    return model.model_validate(params)
