"""ApprovalDecision, DeploymentRecord (tasks P7.2, P7.5) and AuditEvent (P1.5)."""

from __future__ import annotations

from typing import Annotated, Literal

from pydantic import Field, model_validator

from butler_supervisor.domain.primitives import (
    ActorType,
    DottedName,
    Id,
    Sha256,
    Slug,
    StrictModel,
    Timestamp,
    Workspace,
    canonical_json,
    sha256_hex,
)
from butler_supervisor.domain.proposals import ApprovalClass

ED25519_SIGNATURE_PATTERN = r"^[A-Za-z0-9+/]{86}==$"


class ApprovalDecision(StrictModel):
    """Made only by Butler.app after LocalAuthentication; the Supervisor can verify but never create one (ADR-0022)."""

    approval_id: Id
    proposal_id: Id
    proposal_version: Annotated[int, Field(ge=1)]
    approval_class: ApprovalClass
    diff_hash: Sha256
    reviewer_id: Literal["person:local"]
    reviewer_role: Literal["owner"]
    decision: Literal["approved", "rejected", "changes_requested"]
    rationale: str = Field(default="", max_length=1000)
    decided_at: Timestamp
    expires_at: Timestamp
    authentication_reference: Literal["local_authentication:biometry", "local_authentication:password", "test_stub"]
    signing_key_id: Sha256 = Field(description="Lowercase hex SHA-256 of the raw 32-byte Ed25519 public key.")
    signature: Annotated[str, Field(pattern=ED25519_SIGNATURE_PATTERN)]
    workspace_id: Workspace | None = Field(
        default=None, description="The workspace the decision is for, inside the signature. Required on every new "
                                  "decision; absent only on decisions recorded before it was bound.")

    @model_validator(mode="after")
    def _expiry_after_decision(self) -> ApprovalDecision:
        if self.expires_at <= self.decided_at:
            raise ValueError("expires_at must be after decided_at")
        return self

    def signing_payload(self) -> bytes:
        """Exactly what Butler.app signs: every field except the signature itself (an absent workspace is left out,
        as Swift's encoder leaves out a nil, so decisions signed before it was bound still verify)."""
        exclude = {"signature"} | ({"workspace_id"} if self.workspace_id is None else set())
        return canonical_json(self.model_dump(mode="json", exclude=exclude)).encode("utf-8")


class DeploymentRecord(StrictModel):
    deployment_id: Id
    workspace_id: Workspace
    proposal_id: Id | None = None
    proposal_version: Annotated[int, Field(ge=1)] | None = None
    approval_id: Id | None = None
    approved_diff_hash: Sha256 | None = None
    action: Literal["promote", "rollback"]
    trigger: Literal["approval", "guardrail", "manual"]
    environment: Literal["local"] = "local"
    previous_version: Sha256
    deployed_version: Sha256
    deployed_by: Literal["butler_app"]
    deployed_at: Timestamp
    health_status: Literal["pending", "healthy", "degraded", "rolled_back"]
    rollback_target: Sha256
    rollback_status: Literal["not_needed", "requested", "completed", "failed"] | None = None

    @model_validator(mode="after")
    def _promotion_is_approved(self) -> DeploymentRecord:
        approved = (self.proposal_id, self.proposal_version, self.approval_id, self.approved_diff_hash)
        if self.action == "promote" and (self.trigger != "approval" or None in approved):
            raise ValueError("a promotion needs an approval: proposal, version, approval id and diff hash")
        if self.action == "rollback" and self.deployed_version != self.rollback_target:
            raise ValueError("a rollback deploys exactly its rollback target")
        return self


class AuditEvent(StrictModel):
    """Append-only and hash-chained: entry_hash covers every other field, including prev_hash."""

    audit_id: Id
    workspace_id: Workspace
    sequence: Annotated[int, Field(ge=1)]
    occurred_at: Timestamp
    actor_id: Id
    actor_type: ActorType
    action: DottedName
    target_type: Slug
    target_id: Id
    reason: str = Field(default="", max_length=500)
    correlation_id: Id
    outcome: Literal["success", "denied", "failed"]
    before_hash: Sha256 | None = None
    after_hash: Sha256 | None = None
    prev_hash: Sha256 | None = None
    entry_hash: Sha256

    @model_validator(mode="after")
    def _chain(self) -> AuditEvent:
        if (self.sequence == 1) != (self.prev_hash is None):
            raise ValueError("only the first audit entry has no prev_hash")
        if self.entry_hash != audit_entry_hash(self):
            raise ValueError("entry_hash does not match the entry")
        return self


def audit_entry_hash(entry: AuditEvent | dict) -> str:
    data = entry.model_dump(mode="json") if isinstance(entry, AuditEvent) else dict(entry)
    data.pop("entry_hash", None)
    return sha256_hex(data)


def signing_key_id(public_key: bytes) -> str:
    """The id an ApprovalDecision names its key by: SHA-256 of the raw 32-byte Ed25519 public key, lowercase hex.
    Butler.app derives it the same way (`SupervisorApprovalKey.keyID`)."""
    if len(public_key) != 32:
        raise ValueError("an Ed25519 public key is 32 bytes")
    import hashlib

    return hashlib.sha256(public_key).hexdigest()
