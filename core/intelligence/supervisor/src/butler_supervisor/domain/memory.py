"""Supervisor memory (ADR-0023): Butler's institutional memory about itself, separate from product memory."""

from __future__ import annotations

from enum import StrEnum
from typing import Literal

from pydantic import Field, model_validator

from butler_supervisor.domain.lifecycle import MemoryLifecycle, allowed_states, default_lifecycle
from butler_supervisor.domain.primitives import (
    INDEPENDENT_EVIDENCE,
    Domain,
    EpistemicStatus,
    EvidenceRef,
    Id,
    StrictModel,
    Timestamp,
    Unit,
    VersionMap,
    Workspace,
)


class MemoryType(StrEnum):
    EPISODIC = "episodic"  # events and reflections
    SEMANTIC = "semantic"  # substantiated or verified findings
    PROCEDURAL = "procedural"  # promoted bundles and investigation playbooks
    NORMATIVE = "normative"  # charter and policy, read-only mirrors of human-owned files
    HYPOTHESIS = "hypothesis"  # unverified findings and proposals, with expiry
    TASK_STATE = "task_state"  # investigation checkpoints


class SourceRecord(StrictModel):
    record_type: Literal["reflection", "finding", "proposal", "experiment", "deployment", "policy", "playbook",
                         "investigation"]
    record_id: Id


class SupervisorMemoryRecord(StrictModel):
    memory_id: Id
    workspace_id: Workspace
    domain: Literal[Domain.SUPERVISOR] = Domain.SUPERVISOR
    memory_type: MemoryType
    epistemic_status: EpistemicStatus
    title: str = Field(min_length=1, max_length=200)
    summary: str = Field(min_length=1, max_length=2000)
    confidence: Unit
    confidence_rationale: str = Field(min_length=1, max_length=1000)
    evidence: tuple[EvidenceRef, ...] = Field(max_length=20)
    source_record: SourceRecord
    inspected_versions: VersionMap = Field(default_factory=dict)
    supersedes: tuple[Id, ...] = Field(default=(), max_length=8)
    created_at: Timestamp
    expires_at: Timestamp | None = None
    lifecycle: MemoryLifecycle | None = None  # None: the type's default (open for hypotheses, else active)

    @property
    def effective_lifecycle(self) -> MemoryLifecycle:
        return self.lifecycle or default_lifecycle(self.memory_type)

    @model_validator(mode="after")
    def _type_rules(self) -> SupervisorMemoryRecord:
        kind, status = self.memory_type, self.epistemic_status
        if kind is MemoryType.NORMATIVE:
            if status is not EpistemicStatus.DECISION or self.source_record.record_type != "policy":
                raise ValueError("normative memory mirrors human policy: decision status, policy source")
        elif not self.evidence:
            raise ValueError("non-normative memory needs evidence")
        if kind is MemoryType.HYPOTHESIS and self.expires_at is None:
            raise ValueError("hypotheses expire")
        if kind is MemoryType.SEMANTIC and status in {EpistemicStatus.HYPOTHESIS, EpistemicStatus.DECISION}:
            raise ValueError("semantic memory holds substantiated knowledge, not hypotheses or decisions")
        if status is EpistemicStatus.DECISION and kind is not MemoryType.NORMATIVE:
            raise ValueError("decisions are recorded by governance, mirrored only as normative memory")
        if status is EpistemicStatus.VERIFIED and not any(e.source_type in INDEPENDENT_EVIDENCE for e in self.evidence):
            raise ValueError("verified needs independent evidence")
        if self.lifecycle is not None and self.lifecycle not in allowed_states(kind):
            raise ValueError(f"lifecycle {self.lifecycle.value} is not valid for {kind.value} memory")
        expiry_record = self.lifecycle is MemoryLifecycle.EXPIRED  # written after the row's expires_at
        if self.expires_at is not None and self.expires_at <= self.created_at and not expiry_record:
            raise ValueError("expires_at must be after created_at")
        return self
