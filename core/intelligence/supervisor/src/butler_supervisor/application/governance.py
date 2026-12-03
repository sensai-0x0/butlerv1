"""Governance records (S7): approvals Butler.app signed, and deployments Butler.app made.

The Supervisor can verify an approval (it holds the public key from `supervisor.hello`) but never create one: the
private key never leaves Butler.app's Keychain, and it is used only after Touch ID or the Mac password. A recorded
approval moves the proposal by the person's decision; a recorded deployment is checked against the approval, a
passing experiment for the same diff, and the bundle actually active, before the proposal moves on.
"""

from __future__ import annotations

import base64
import binascii
from datetime import timedelta

from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey
from sqlalchemy import select

from butler_supervisor.application.bundles import baseline
from butler_supervisor.application.experiments import ExperimentRunner
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.proposals import NO_EXPERIMENT_CLASSES, ProposalBook, transition
from butler_supervisor.domain.governance import ApprovalDecision, DeploymentRecord, signing_key_id
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.storage.clock import Clock, from_us, system_clock, to_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES

DECISION_STATUS = {"approved": "approved", "rejected": "rejected", "changes_requested": "proposed"}


class GovernanceError(ValueError):
    """The record does not authorise what it claims to (wrong proposal, key, signature, time, state)."""


def signature_ok(approval: ApprovalDecision, public_key: bytes) -> bool:
    try:
        Ed25519PublicKey.from_public_bytes(public_key).verify(
            base64.b64decode(approval.signature, validate=True), approval.signing_payload())
    except (InvalidSignature, ValueError, binascii.Error):
        return False
    return True


def approval_problem(approval: ApprovalDecision, proposal: ImprovementProposal, public_key: bytes, now_us: int,
                     ttl_hours: int) -> str | None:
    """None when this signed decision is about exactly this proposal, now, by the key Butler.app announced."""
    if (approval.proposal_version != proposal.version or approval.approval_class != proposal.approval_class
            or approval.diff_hash != proposal.proposed_diff_hash):
        return "the decision is not about this version of the proposal"
    if len(public_key) != 32 or approval.signing_key_id != signing_key_id(public_key):
        return "unknown signing key"
    if not signature_ok(approval, public_key):
        return "the signature does not verify"
    if approval.expires_at - approval.decided_at > timedelta(hours=ttl_hours):
        return "the decision is valid for longer than policy allows"
    if not to_us(approval.decided_at) <= now_us < to_us(approval.expires_at):
        return "the decision is not valid now"
    if proposal.status != "awaiting_approval":
        return f"a {proposal.status} proposal is not waiting for a decision"
    return None


class Governance:
    def __init__(self, store: Store, policy: SupervisorPolicy, public_key: bytes, clock: Clock = system_clock) -> None:
        self._store = store
        self._policy = policy
        self._key = public_key
        self._clock = clock
        self._records = RecordStore(store, clock, actor_id="butler-app")
        self.proposals = ProposalBook(store, self._records, clock)

    # --- approvals -------------------------------------------------------------------------------------------

    def approval(self, approval_id: str) -> ApprovalDecision | None:
        table = TABLES["approval_decisions"]
        with self._store.engine.connect() as connection:
            raw = connection.execute(select(table.c.record_json).where(table.c.approval_id == approval_id)).scalar()
        return None if raw is None else ApprovalDecision.model_validate_json(raw)

    def record_approval(self, approval: ApprovalDecision) -> ImprovementProposal:
        proposal = self.proposals.latest(approval.proposal_id)
        if proposal is None:
            raise LookupError(approval.proposal_id)
        if self.approval(approval.approval_id) is not None:
            return proposal  # delivered twice: already recorded
        problem = approval_problem(approval, proposal, self._key, self._clock(),
                                   self._policy.approval_ttl_hours(proposal.approval_class))
        if problem is not None:
            raise GovernanceError(problem)
        self._records.add_approval(approval)
        return self.proposals.save(self.proposals_transition(proposal, DECISION_STATUS[approval.decision]))

    def proposals_transition(self, proposal: ImprovementProposal, to: str,
                             actor: str = "person") -> ImprovementProposal:
        """Governance moves are the person's (recorded by Butler.app); acceptance after monitoring is the
        Supervisor's, under the approval that fixed the guardrails."""
        return transition(proposal, to, from_us(self._clock()), actor=actor)

    # --- deployments -----------------------------------------------------------------------------------------

    def deployments(self) -> list[DeploymentRecord]:
        table = TABLES["deployment_records"]
        with self._store.engine.connect() as connection:
            rows = connection.execute(select(table.c.record_json).order_by(table.c.deployed_at_us)).scalars().all()
        return [DeploymentRecord.model_validate_json(r) for r in rows]

    def active_version(self) -> str:
        records = self.deployments()
        return records[-1].deployed_version if records else baseline().version()

    def current_promotion(self) -> DeploymentRecord | None:
        """The promotion now in force (not yet rolled back), if any."""
        records = self.deployments()
        if records and records[-1].action == "promote":
            return records[-1]
        return None

    def bundle_bytes(self, version: str) -> bytes:
        table = TABLES["bundle_versions"]
        with self._store.engine.connect() as connection:
            raw = connection.execute(select(table.c.canonical).where(table.c.bundle_version == version)).scalar()
        if raw is None:
            raise LookupError(version)
        return bytes(raw)

    def _passed_experiment(self, proposal: ImprovementProposal) -> bool:
        runs = ExperimentRunner(self._store, self._records, clock=self._clock).history(proposal.proposal_id)
        return any(r.result == "passed" and r.proposal_version == proposal.version
                   and r.diff_hash == proposal.proposed_diff_hash for r in runs)

    def _check_promotion(self, record: DeploymentRecord) -> ImprovementProposal:
        proposal = self.proposals.latest(record.proposal_id or "")
        approval = self.approval(record.approval_id or "")
        if proposal is None or approval is None:
            raise GovernanceError("the promotion names an unknown proposal or approval")
        if proposal.status != "approved" or approval.decision != "approved":
            raise GovernanceError("only an approved proposal can be promoted")
        matches = (approval.proposal_id == proposal.proposal_id
                   and record.proposal_version == approval.proposal_version == proposal.version
                   and record.approved_diff_hash == approval.diff_hash == proposal.proposed_diff_hash)
        if not matches:
            raise GovernanceError("the promotion does not match the approval")
        if not record.deployed_at < approval.expires_at:
            raise GovernanceError("the approval expired before the promotion")
        if proposal.approval_class not in NO_EXPERIMENT_CLASSES and not self._passed_experiment(proposal):
            raise GovernanceError("no passing experiment for this diff")
        if record.deployed_version != proposal.candidate_bundle_version:
            raise GovernanceError("the deployed bundle is not the approved candidate")
        if record.previous_version != self.active_version() or record.rollback_target != record.previous_version:
            raise GovernanceError("the promotion does not start from the active bundle")
        return proposal

    def _check_rollback(self, record: DeploymentRecord) -> ImprovementProposal | None:
        promotion = self.current_promotion()
        if promotion is None:
            raise GovernanceError("there is no promotion to roll back")
        restores = (record.previous_version == promotion.deployed_version
                    and record.deployed_version == promotion.rollback_target)
        if not restores:
            raise GovernanceError("a rollback must restore the promotion's rollback target")
        if record.trigger == "approval":
            raise GovernanceError("a rollback is triggered by a guardrail or by hand")
        return self.proposals.latest(promotion.proposal_id or "")

    def _require_bundles(self, record: DeploymentRecord) -> None:
        for version in {record.deployed_version, record.rollback_target}:
            self.bundle_bytes(version)  # both must be bundles the Supervisor knows (raises LookupError)

    def record_deployment(self, record: DeploymentRecord) -> ImprovementProposal | None:
        if record.workspace_id != self._store.workspace_id:
            raise GovernanceError("the deployment belongs to another workspace")
        if any(d.deployment_id == record.deployment_id for d in self.deployments()):
            return self.proposals.latest(record.proposal_id or "") if record.proposal_id else None
        if record.action == "promote":
            proposal = self._check_promotion(record)
            self._require_bundles(record)
            self._records.add_deployment(record)
            for step in ("staged", "promoted", "monitoring"):
                proposal = self.proposals.save(self.proposals_transition(proposal, step))
            return proposal
        proposal = self._check_rollback(record)
        self._require_bundles(record)
        self._records.add_deployment(record)
        if proposal is not None and proposal.status == "monitoring":
            return self.proposals.save(self.proposals_transition(proposal, "rolled_back"))
        return proposal
