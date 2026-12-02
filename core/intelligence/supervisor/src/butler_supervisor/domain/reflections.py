"""Reflection and Finding (tasks P3.1, P3.4, P3.5) with epistemic discipline enforced in the contract."""

from __future__ import annotations

from typing import Annotated, Literal

from pydantic import Field, model_validator

from butler_supervisor.domain.primitives import (
    INDEPENDENT_EVIDENCE,
    Claim,
    EpistemicStatus,
    EvidenceRef,
    Id,
    Sha256,
    StrictModel,
    Timestamp,
    Unit,
    VersionId,
    VersionMap,
    Workspace,
)

Claims = Annotated[tuple[Claim, ...], Field(max_length=20)]
# Statuses that assert something about the world must point at evidence.
_NEEDS_EVIDENCE = {EpistemicStatus.OBSERVED, EpistemicStatus.INFERRED, EpistemicStatus.VERIFIED}


class Reflection(StrictModel):
    reflection_id: Id
    scope: Literal["session", "workflow", "system"]
    scope_id: Id
    workspace_id: Workspace
    created_at: Timestamp
    generator_version: VersionId
    inspected_versions: VersionMap = Field(default_factory=dict)
    evidence: tuple[EvidenceRef, ...] = Field(min_length=1, max_length=64)
    observations: Claims = ()
    outcomes: Claims = ()
    failures: Claims = ()
    corrections: Claims = ()
    uncertainties: Claims = ()
    candidate_lessons: Claims = ()
    status: Literal["draft", "accepted", "superseded"]
    supersedes: tuple[Id, ...] = Field(default=(), max_length=8)

    @model_validator(mode="after")
    def _claims_are_grounded(self) -> Reflection:
        known = {e.evidence_id for e in self.evidence}
        independent = {e.evidence_id for e in self.evidence if e.source_type in INDEPENDENT_EVIDENCE}
        for claim in self.all_claims():
            if claim.epistemic_status is EpistemicStatus.DECISION:
                raise ValueError("a reflection cannot record decisions; decisions come from governance")
            if claim.epistemic_status in _NEEDS_EVIDENCE and not claim.evidence_ids:
                raise ValueError(f"{claim.epistemic_status} claim without evidence must be a hypothesis")
            if unknown := set(claim.evidence_ids) - known:
                raise ValueError(f"claim cites unknown evidence {sorted(unknown)}")
            if claim.epistemic_status is EpistemicStatus.VERIFIED and not set(claim.evidence_ids) & independent:
                raise ValueError("verified needs independent evidence (eval run, deterministic check or experiment)")
        return self

    def all_claims(self) -> tuple[Claim, ...]:
        return (*self.observations, *self.outcomes, *self.failures, *self.corrections, *self.uncertainties,
                *self.candidate_lessons)


FindingCategory = Literal["memory", "agent", "skill", "architecture", "workflow", "routing", "retrieval", "prompt"]
FindingStatus = Literal["identified", "investigating", "substantiated", "disputed", "resolved", "superseded"]


class Finding(StrictModel):
    finding_id: Id
    workspace_id: Workspace
    category: FindingCategory
    title: str = Field(min_length=1, max_length=200)
    description: str = Field(min_length=1, max_length=4000)
    signature: Sha256 = Field(description="Deduplication key over category, components and failure pattern.")
    epistemic_status: EpistemicStatus
    confidence: Unit
    confidence_rationale: str = Field(min_length=1, max_length=1000)
    evidence: tuple[EvidenceRef, ...] = Field(min_length=1, max_length=64)
    supporting_reflections: tuple[Id, ...] = Field(default=(), max_length=64)
    affected_components: tuple[Id, ...] = Field(min_length=1, max_length=16)
    inspected_versions: VersionMap
    first_observed_at: Timestamp
    last_observed_at: Timestamp
    status: FindingStatus
    supersedes: tuple[Id, ...] = Field(default=(), max_length=8)

    @model_validator(mode="after")
    def _status_is_supported(self) -> Finding:
        if self.last_observed_at < self.first_observed_at:
            raise ValueError("last_observed_at precedes first_observed_at")
        if self.epistemic_status is EpistemicStatus.DECISION:
            raise ValueError("findings are diagnoses, not decisions")
        independent = any(e.source_type in INDEPENDENT_EVIDENCE for e in self.evidence)
        if self.epistemic_status is EpistemicStatus.VERIFIED and not independent:
            raise ValueError("verified needs independent evidence (eval run, deterministic check or experiment)")
        if self.status == "substantiated" and self.epistemic_status is EpistemicStatus.HYPOTHESIS:
            raise ValueError("a substantiated finding cannot be a hypothesis")
        return self
