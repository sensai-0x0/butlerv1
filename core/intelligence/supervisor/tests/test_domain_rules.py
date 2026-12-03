"""Cross-field rules JSON Schema cannot express: hashes, epistemics, approvals, lifecycle constraints."""

from __future__ import annotations

import copy

import pytest
from pydantic import TypeAdapter, ValidationError

import factories as f
from butler_supervisor.domain.events import ModelCallPayload, SupervisorEvent, payload_hash
from butler_supervisor.domain.governance import ApprovalDecision, AuditEvent, DeploymentRecord
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.primitives import canonical_json
from butler_supervisor.domain.proposals import ChangeOp, ExperimentRun, ImprovementProposal
from butler_supervisor.domain.reflections import Finding, Reflection

EVENTS = TypeAdapter(SupervisorEvent)


def _with(base: dict, **changes: object) -> dict:
    return copy.deepcopy(base) | changes


# --- events -----------------------------------------------------------------------------------------------


def test_payload_hash_must_match() -> None:
    event = f.event("model.call")
    event["payload"]["latency_ms"] = 1
    with pytest.raises(ValidationError, match="payload_hash"):
        EVENTS.validate_python(event)


def test_payload_hash_helper_matches_producers() -> None:
    payload = ModelCallPayload.model_validate(f.PAYLOADS["model.call"])
    assert payload_hash(payload) == f.event("model.call")["payload_hash"]


def test_naive_timestamps_rejected() -> None:
    with pytest.raises(ValidationError):
        EVENTS.validate_python(_with(f.event("model.call"), occurred_at="2026-12-03T01:00:00"))


def test_canonical_json_is_compact_sorted_and_rejects_nan() -> None:
    assert canonical_json({"b": 1, "a": [True, None]}) == '{"a":[true,null],"b":1}'
    with pytest.raises(ValueError):
        canonical_json({"x": float("nan")})


# --- reflections and findings -------------------------------------------------------------------------------


@pytest.mark.parametrize(("claim", "message"), [
    ({"text": "x", "epistemic_status": "observed"}, "hypothesis"),
    ({"text": "x", "epistemic_status": "inferred", "evidence_ids": ["ev-9"]}, "unknown evidence"),
    ({"text": "x", "epistemic_status": "verified", "evidence_ids": ["ev-1"]}, "independent"),
    ({"text": "x", "epistemic_status": "decision", "evidence_ids": ["ev-1"]}, "decisions"),
])
def test_reflection_claims_are_grounded(claim: dict, message: str) -> None:
    with pytest.raises(ValidationError, match=message):
        Reflection.model_validate(_with(f.reflection(), observations=[claim]))


def test_reflection_lists_all_claims() -> None:
    assert len(Reflection.model_validate(f.reflection()).all_claims()) == 3


@pytest.mark.parametrize(("changes", "message"), [
    ({"epistemic_status": "verified"}, "independent"),
    ({"epistemic_status": "decision"}, "decisions"),
    ({"epistemic_status": "hypothesis"}, "substantiated"),
    ({"last_observed_at": "2026-12-02T00:00:00Z"}, "precedes"),
])
def test_finding_rules(changes: dict, message: str) -> None:
    with pytest.raises(ValidationError, match=message):
        Finding.model_validate(_with(f.finding(), **changes))


def test_finding_verified_with_eval_evidence() -> None:
    finding = _with(f.finding(), epistemic_status="verified",
                    evidence=[f.evidence("ev-2", "eval_run", "eval-routing-1")])
    assert Finding.model_validate(finding).epistemic_status == "verified"


# --- proposals and experiments ------------------------------------------------------------------------------


@pytest.mark.parametrize(("changes", "message"), [
    ({"proposed_diff_hash": "0" * 64}, "proposed_diff_hash"),
    ({"proposal_type": "agent_create"}, "cannot use approval class"),
    ({"candidate_bundle_version": None}, "candidate bundle"),
    ({"updated_at": "2026-12-02T00:00:00Z"}, "precedes"),
])
def test_proposal_rules(changes: dict, message: str) -> None:
    with pytest.raises(ValidationError, match=message):
        ImprovementProposal.model_validate(_with(f.proposal(), **changes))


def test_repo_proposals_never_promote_in_app() -> None:
    repo = f.proposal(approval_class="repo", proposal_type="prompt_update", candidate_bundle_version=None)
    assert ImprovementProposal.model_validate(repo).approval_class == "repo"
    with pytest.raises(ValidationError, match="never staged or promoted"):
        ImprovementProposal.model_validate(_with(repo, status="promoted"))


def test_change_op_remove_has_no_value() -> None:
    with pytest.raises(ValidationError):
        ChangeOp.model_validate({"op": "remove", "path": "/a", "value": 1})


@pytest.mark.parametrize(("changes", "message"), [
    ({"regressions": ["latency.p95"]}, "regressions"),
    ({"completed_at": None}, "completed_at"),
    ({"completed_at": "2026-12-02T00:00:00Z"}, "precedes"),
])
def test_experiment_rules(changes: dict, message: str) -> None:
    with pytest.raises(ValidationError, match=message):
        ExperimentRun.model_validate(_with(f.experiment(), **changes))


# --- governance --------------------------------------------------------------------------------------------


def test_approval_signing_payload_excludes_signature_and_is_canonical() -> None:
    approval = ApprovalDecision.model_validate(f.approval())
    payload = approval.signing_payload()
    assert b"signature\"" not in payload and payload == canonical_json(
        approval.model_dump(mode="json", exclude={"signature", "workspace_id"})).encode()
    bound = approval.model_copy(update={"workspace_id": "ws-local"})
    assert bound.signing_payload() != payload and b'"workspace_id":"ws-local"' in bound.signing_payload()
    with pytest.raises(ValidationError, match="expires_at"):
        ApprovalDecision.model_validate(f.approval(expires_at=f.T0))


@pytest.mark.parametrize(("changes", "message"), [
    ({"approval_id": None}, "needs an approval"),
    ({"trigger": "manual"}, "needs an approval"),
    ({"action": "rollback", "trigger": "guardrail"}, "rollback target"),
])
def test_deployment_rules(changes: dict, message: str) -> None:
    with pytest.raises(ValidationError, match=message):
        DeploymentRecord.model_validate(f.deployment(**changes))


def test_audit_chain() -> None:
    first = AuditEvent.model_validate(f.audit())
    second = AuditEvent.model_validate(f.audit(2, prev_hash=first.entry_hash))
    assert second.prev_hash == first.entry_hash
    with pytest.raises(ValidationError, match="first audit entry"):
        AuditEvent.model_validate(f.audit(2))
    tampered = f.audit()
    tampered["reason"] = "edited later"
    with pytest.raises(ValidationError, match="entry_hash"):
        AuditEvent.model_validate(tampered)


# --- supervisor memory --------------------------------------------------------------------------------------


@pytest.mark.parametrize(("changes", "message"), [
    ({"memory_type": "normative"}, "normative"),
    ({"evidence": []}, "needs evidence"),
    ({"memory_type": "hypothesis", "epistemic_status": "hypothesis"}, "expire"),
    ({"epistemic_status": "hypothesis"}, "semantic memory"),
    ({"memory_type": "episodic", "epistemic_status": "decision"}, "governance"),
    ({"epistemic_status": "verified"}, "independent"),
    ({"memory_type": "episodic", "expires_at": f.T0}, "after created_at"),
])
def test_memory_rules(changes: dict, message: str) -> None:
    with pytest.raises(ValidationError, match=message):
        SupervisorMemoryRecord.model_validate(f.memory_record(**changes))
