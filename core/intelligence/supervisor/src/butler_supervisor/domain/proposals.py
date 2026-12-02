"""ImprovementProposal (tasks P5.1-P5.4) and ExperimentRun (P6.3, P6.6)."""

from __future__ import annotations

from typing import Annotated, Any, Literal

from pydantic import Field, model_validator

from butler_supervisor.domain.primitives import (
    EvidenceRef,
    Id,
    Sha256,
    StrictModel,
    Timestamp,
    Unit,
    VersionId,
    VersionMap,
    Workspace,
    sha256_hex,
)

ProposalType = Literal[
    "memory_restructure", "memory_promotion", "memory_retirement",
    "skill_create", "skill_update", "skill_merge", "skill_retire",
    "agent_create", "agent_update", "agent_retire", "agent_routing_change",
    "prompt_update", "workflow_update", "retrieval_update", "evaluation_update", "architecture_change",
]
ApprovalClass = Literal["bundle.low", "bundle.routing", "bundle.prompt_select", "memory.lifecycle", "repo"]
ProposalStatus = Literal[
    "identified", "investigating", "proposed", "awaiting_evaluation", "evaluating", "awaiting_approval",
    "approved", "staged", "promoted", "monitoring", "accepted",
    "rejected", "withdrawn", "blocked", "superseded", "rolled_back",
]
Level = Literal["low", "medium", "high"]
Statement = Annotated[str, Field(min_length=1, max_length=300)]

# Which proposal types each in-app class may carry; "repo" carries any type but is never promoted in-app.
CLASS_TYPES: dict[str, frozenset[str]] = {
    "bundle.low": frozenset({"retrieval_update"}),
    "bundle.routing": frozenset({"agent_routing_change"}),
    "bundle.prompt_select": frozenset({"prompt_update"}),
    "memory.lifecycle": frozenset({"memory_restructure", "memory_promotion", "memory_retirement"}),
}
_IN_APP_ONLY_STATES = {"staged", "promoted", "monitoring", "accepted", "rolled_back"}


class ChangeOp(StrictModel):
    """One RFC 6902-style operation against the baseline bundle (or a lesson record for memory.lifecycle)."""

    op: Literal["add", "replace", "remove"]
    path: Annotated[str, Field(pattern=r"^(/[A-Za-z0-9_.-]{1,64}){1,8}$")]
    value: Any = None

    @model_validator(mode="after")
    def _remove_has_no_value(self) -> ChangeOp:
        if self.op == "remove" and self.value is not None:
            raise ValueError("remove takes no value")
        return self


class PriorityScore(StrictModel):
    """Visible components, never collapsed into one opaque number (task P5.4)."""

    impact: Unit
    confidence: Unit
    risk: Unit
    effort: Unit
    reversibility: Unit
    alignment: Unit


def diff_hash(changes: tuple[ChangeOp, ...]) -> str:
    return sha256_hex([c.model_dump(mode="json") for c in changes])


class ImprovementProposal(StrictModel):
    proposal_id: Id
    workspace_id: Workspace
    proposal_type: ProposalType
    approval_class: ApprovalClass
    title: str = Field(min_length=1, max_length=200)
    problem_statement: str = Field(min_length=1, max_length=4000)
    supporting_findings: tuple[Id, ...] = Field(min_length=1, max_length=16)
    supporting_evidence: tuple[EvidenceRef, ...] = Field(min_length=1, max_length=64)
    affected_components: tuple[Id, ...] = Field(min_length=1, max_length=16)
    baseline_versions: VersionMap
    proposed_changes: tuple[ChangeOp, ...] = Field(min_length=1, max_length=32)
    proposed_diff_hash: Sha256
    candidate_bundle_version: Sha256 | None = None
    expected_benefits: tuple[Statement, ...] = Field(min_length=1, max_length=8)
    expected_risks: tuple[Statement, ...] = Field(max_length=8)
    confidence: Unit
    priority: PriorityScore
    impact: Level
    implementation_complexity: Level
    evaluation_plan_id: Id
    rollback_plan: str = Field(min_length=1, max_length=2000)
    status: ProposalStatus
    proposer_id: Id
    created_at: Timestamp
    updated_at: Timestamp
    version: Annotated[int, Field(ge=1)]
    supersedes: tuple[Id, ...] = Field(default=(), max_length=8)

    @model_validator(mode="after")
    def _consistent(self) -> ImprovementProposal:
        if self.proposed_diff_hash != diff_hash(self.proposed_changes):
            raise ValueError("proposed_diff_hash does not match proposed_changes")
        if self.updated_at < self.created_at:
            raise ValueError("updated_at precedes created_at")
        allowed = CLASS_TYPES.get(self.approval_class)
        if allowed is not None and self.proposal_type not in allowed:
            raise ValueError(f"{self.proposal_type} cannot use approval class {self.approval_class}")
        is_bundle = self.approval_class.startswith("bundle.")
        if is_bundle != (self.candidate_bundle_version is not None):
            raise ValueError("bundle classes need a candidate bundle; other classes must not have one")
        if self.approval_class == "repo" and self.status in _IN_APP_ONLY_STATES:
            raise ValueError("repo proposals are never staged or promoted in-app")
        return self


ExperimentResult = Literal["passed", "failed", "inconclusive", "error"]
MetricName = Annotated[str, Field(pattern=r"^[a-z][a-z0-9_.]{0,63}$")]


class ReproducibilityManifest(StrictModel):
    runtime_version: VersionId
    supervisor_version: VersionId
    dataset_version: Sha256
    evaluator_version: VersionId
    provider: Literal["fake"]
    seed: int | None = None
    baseline_bundle_version: Sha256
    candidate_bundle_version: Sha256
    cases: Annotated[int, Field(ge=1, le=5000)]


class ExperimentRun(StrictModel):
    experiment_id: Id
    proposal_id: Id
    proposal_version: Annotated[int, Field(ge=1)]
    diff_hash: Sha256
    environment: Literal["fixture_fake"]
    started_at: Timestamp
    completed_at: Timestamp | None = None
    baseline_metrics: dict[MetricName, float] = Field(max_length=64)
    candidate_metrics: dict[MetricName, float] = Field(max_length=64)
    regressions: tuple[MetricName, ...] = Field(max_length=64)
    failure_examples: tuple[EvidenceRef, ...] = Field(max_length=20)
    reproducibility_manifest: ReproducibilityManifest
    result: ExperimentResult

    @model_validator(mode="after")
    def _complete(self) -> ExperimentRun:
        if self.result in {"passed", "failed"} and self.completed_at is None:
            raise ValueError("a decided experiment needs completed_at")
        if self.completed_at is not None and self.completed_at < self.started_at:
            raise ValueError("completed_at precedes started_at")
        if self.result == "passed" and self.regressions:
            raise ValueError("an experiment with regressions cannot pass")
        return self
