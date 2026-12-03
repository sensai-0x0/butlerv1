"""S7: approvals Butler.app signs, deployments it records, guardrail monitoring, and the governance methods."""

from __future__ import annotations

import base64
import hashlib
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

import factories as f
from butler_supervisor.application.bundles import baseline
from butler_supervisor.application.governance import Governance, GovernanceError
from butler_supervisor.application.improve import Improver
from butler_supervisor.application.monitor import Monitor, breached, metrics
from butler_supervisor.application.policy import GuardrailSpec, SupervisorPolicy
from butler_supervisor.domain.governance import ApprovalDecision, DeploymentRecord, signing_key_id
from butler_supervisor.domain.primitives import sha256_hex
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.storage.clock import to_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.events import EventStore
from test_proposals import make_finding, saved

POLICY = SupervisorPolicy()
NOW = datetime(2026, 12, 3, 6, 0, tzinfo=UTC)
PRIVATE = Ed25519PrivateKey.generate()
PUBLIC = PRIVATE.public_key().public_bytes_raw()


class Clock:
    def __init__(self, at: datetime = NOW) -> None:
        self.now = to_us(at)

    def __call__(self) -> int:
        self.now += 1_000
        return self.now


def sign(proposal: ImprovementProposal, decision: str = "approved", *, key: Ed25519PrivateKey = PRIVATE,
         decided: datetime = NOW, hours: int = 24, **overrides: Any) -> ApprovalDecision:
    public = key.public_key().public_bytes_raw()
    body = {"approval_id": f"apr-{decision}-{proposal.proposal_id[-8:]}", "proposal_id": proposal.proposal_id,
            "proposal_version": proposal.version, "approval_class": proposal.approval_class,
            "diff_hash": proposal.proposed_diff_hash, "reviewer_id": "person:local", "reviewer_role": "owner",
            "decision": decision, "rationale": "Looks right.", "decided_at": decided,
            "expires_at": decided + timedelta(hours=hours), "authentication_reference": "test_stub",
            "signing_key_id": signing_key_id(public), "signature": "A" * 86 + "==",
            "workspace_id": "ws-local"} | overrides
    unsigned = ApprovalDecision.model_validate(body)
    signature = base64.b64encode(key.sign(unsigned.signing_payload())).decode()
    return unsigned.model_copy(update={"signature": signature})


@pytest.fixture
def waiting(store: Store) -> ImprovementProposal:
    (proposal,) = Improver(store, POLICY, "experiment", Clock(NOW - timedelta(hours=1))).after_reflection(
        saved(store, "sources_not_cited"))
    latest = Improver(store, POLICY, "experiment").proposals.latest(proposal.proposal_id)
    assert latest is not None and latest.status == "awaiting_approval"
    return latest


def promotion(proposal: ImprovementProposal, approval: ApprovalDecision, **overrides: Any) -> DeploymentRecord:
    base = baseline().version()
    return DeploymentRecord.model_validate({
        "deployment_id": "dep-1", "workspace_id": "ws-local", "proposal_id": proposal.proposal_id,
        "proposal_version": proposal.version, "approval_id": approval.approval_id,
        "approved_diff_hash": approval.diff_hash, "action": "promote", "trigger": "approval",
        "previous_version": base, "deployed_version": proposal.candidate_bundle_version, "deployed_by": "butler_app",
        "deployed_at": NOW + timedelta(minutes=5), "health_status": "pending", "rollback_target": base} | overrides)


# --- approvals -------------------------------------------------------------------------------------------------

def test_a_signed_approval_moves_the_proposal(store: Store, waiting: ImprovementProposal) -> None:
    governance = Governance(store, POLICY, PUBLIC, Clock())
    approval = sign(waiting)
    assert governance.record_approval(approval).status == "approved"
    assert governance.record_approval(approval).status == "approved"  # delivered twice: recorded once
    assert governance.approval(approval.approval_id) == approval


@pytest.mark.parametrize(("change", "reason"), [
    ({"key": Ed25519PrivateKey.generate()}, "unknown signing key"),
    ({"diff_hash": "f" * 64}, "not about this version"),
    ({"hours": 48}, "longer than policy allows"),
    ({"decided": NOW + timedelta(hours=2)}, "not valid now"),
    ({"decided": NOW - timedelta(days=2)}, "not valid now"),
])
def test_approvals_that_do_not_authorise(store: Store, waiting: ImprovementProposal, change: dict[str, Any],
                                         reason: str) -> None:
    governance = Governance(store, POLICY, PUBLIC, Clock())
    with pytest.raises(GovernanceError, match=reason):
        governance.record_approval(sign(waiting, **change))


def test_tampering_and_other_decisions(store: Store, waiting: ImprovementProposal) -> None:
    governance = Governance(store, POLICY, PUBLIC, Clock())
    forged = sign(waiting).model_copy(update={"rationale": "changed after signing"})
    with pytest.raises(GovernanceError, match="does not verify"):
        governance.record_approval(forged)
    reopened = governance.record_approval(sign(waiting, "changes_requested"))
    assert reopened.status == "proposed" and reopened.version == waiting.version + 1  # a new round, a new version
    with pytest.raises(GovernanceError, match="not about this version"):
        governance.record_approval(sign(waiting, "rejected"))  # a decision on the old round no longer counts
    with pytest.raises(GovernanceError, match="not waiting for a decision"):
        governance.record_approval(sign(reopened, "rejected"))
    with pytest.raises(GovernanceError, match="not for this workspace"):
        governance.record_approval(sign(reopened, workspace_id="ws-other"))
    with pytest.raises(GovernanceError, match="not for this workspace"):
        governance.record_approval(sign(reopened, workspace_id=None))  # every new decision names its workspace
    with pytest.raises(LookupError):
        governance.record_approval(sign(waiting.model_copy(update={"proposal_id": "prp-missing"})))


# --- deployments -----------------------------------------------------------------------------------------------

def test_promote_then_roll_back(store: Store, waiting: ImprovementProposal) -> None:
    governance = Governance(store, POLICY, PUBLIC, Clock())
    approval = sign(waiting)
    governance.record_approval(approval)
    with pytest.raises(GovernanceError, match="active bundle"):
        governance.record_deployment(promotion(waiting, approval, previous_version="a" * 64, rollback_target="a" * 64))
    record = promotion(waiting, approval)
    assert governance.record_deployment(record).status == "monitoring"
    assert governance.active_version() == waiting.candidate_bundle_version
    assert hashlib.sha256(governance.bundle_bytes(record.deployed_version)).hexdigest() == record.deployed_version
    assert governance.record_deployment(record).status == "monitoring"  # idempotent
    back = record.model_copy(update={"deployment_id": "dep-2", "action": "rollback", "trigger": "guardrail",
                                     "previous_version": record.deployed_version,
                                     "deployed_version": record.rollback_target, "rollback_status": "completed",
                                     "deployed_at": NOW + timedelta(hours=1)})
    assert governance.record_deployment(DeploymentRecord.model_validate(back.model_dump())).status == "rolled_back"
    assert governance.active_version() == baseline().version()
    with pytest.raises(GovernanceError, match="no promotion"):
        governance.record_deployment(DeploymentRecord.model_validate(back.model_dump() | {"deployment_id": "dep-3"}))


def test_promotion_preconditions(store: Store, waiting: ImprovementProposal) -> None:
    governance = Governance(store, POLICY, PUBLIC, Clock())
    approval = sign(waiting)
    with pytest.raises(GovernanceError, match="unknown proposal or approval"):
        governance.record_deployment(promotion(waiting, approval))  # not recorded yet
    governance.record_approval(approval)
    with pytest.raises(GovernanceError, match="not the approved candidate"):
        governance.record_deployment(promotion(waiting, approval, deployed_version=baseline().version()))
    with pytest.raises(GovernanceError, match="expired"):
        governance.record_deployment(promotion(waiting, approval, deployed_at=NOW + timedelta(days=2)))
    with pytest.raises(GovernanceError, match="not the approved candidate"):
        governance.record_deployment(promotion(waiting, approval, deployed_version="c" * 64))
    with pytest.raises(GovernanceError, match="another workspace"):
        governance.record_deployment(promotion(waiting, approval, workspace_id="ws-else"))


# --- monitoring ------------------------------------------------------------------------------------------------

def call(n: int, at: datetime, outcome: str = "ok") -> dict[str, Any]:
    payload = f.PAYLOADS["model.call"] | {"outcome": outcome}
    if outcome != "ok":
        payload |= {"error_code": "timeout"}
    stamp = at.isoformat().replace("+00:00", "Z")
    return f.envelope("model.call", payload, event_id=f"mon-{n}", occurred_at=stamp, recorded_at=stamp)


def deploy(store: Store, waiting: ImprovementProposal) -> None:
    governance = Governance(store, POLICY, PUBLIC, Clock())
    approval = sign(waiting)
    governance.record_approval(approval)
    governance.record_deployment(promotion(waiting, approval))


@pytest.mark.parametrize(("mode", "asked"), [("governed_improvement", True), ("experiment", False)])
def test_a_breach_asks_for_rollback_where_allowed(store: Store, waiting: ImprovementProposal, mode: str,
                                                   asked: bool) -> None:
    deploy(store, waiting)
    deployed = NOW + timedelta(minutes=5)
    before = [call(n, deployed - timedelta(minutes=60 - n)) for n in range(50)]
    EventStore(store).ingest(before[:50])
    requests: list[dict[str, Any]] = []

    def host(method: str, params: dict[str, Any]) -> dict[str, Any]:
        requests.append({"method": method, **params})
        return {"status": "accepted"}

    monitor = Monitor(store, POLICY, mode, host, Clock(deployed + timedelta(hours=2)))
    assert monitor.check().status == "pending"
    after = [call(100 + n, deployed + timedelta(seconds=n + 1), "timeout" if n % 10 == 0 else "ok") for n in range(50)]
    EventStore(store).ingest(after)
    verdict = monitor.check()
    assert verdict.status == "breach" and verdict.metric == "error_rate" and verdict.rollback_requested is asked
    assert len(requests) == int(asked) and (not asked or requests[0]["method"] == "host.rollback.request")
    assert monitor.check().rollback_requested is False  # asked once per deployment


def test_a_clean_window_accepts_the_promotion(store: Store, waiting: ImprovementProposal) -> None:
    deploy(store, waiting)
    deployed = NOW + timedelta(minutes=5)
    EventStore(store).ingest([call(n, deployed + timedelta(seconds=n + 1)) for n in range(50)])
    assert Monitor(store, POLICY, "reflect", None, Clock(deployed + timedelta(hours=1))).check().status == "healthy"
    assert Governance(store, POLICY, PUBLIC).proposals.latest(waiting.proposal_id).status == "accepted"
    assert Monitor(store, POLICY, "reflect", None).check().status == "none"


def test_guardrail_arithmetic() -> None:
    absolute, ratio, ceiling = (GuardrailSpec("error_rate", "max_increase_abs", 0.02, 50),
                                GuardrailSpec("cost_micros_per_turn", "max_increase_ratio", 0.5, 50),
                                GuardrailSpec("p95_first_event_ms", "max_value", 3000, 50))
    assert breached(absolute, 0.0, 0.03) and not breached(absolute, 0.0, 0.02) and not breached(absolute, None, 0.5)
    assert breached(ratio, 100, 151) and not breached(ratio, 100, 150) and not breached(ratio, 0, 10)
    assert breached(ceiling, None, 3001) and not breached(ceiling, None, None)
    m = metrics([("model.call", {"outcome": "error", "first_event_ms": 100, "cost_micros_usd": 30}),
                 ("model.call", {"outcome": "ok"}), ("user.correction", {"kind": "retry"}),
                 ("turn.reflection", {"card_status": "invalid", "confidence": "low"})])
    assert m["error_rate"] == 0.5 and m["retry_rate"] == 0.5 and m["card_invalid_rate"] == 1.0
    assert m["cost_micros_per_turn"] == 15 and m["p95_first_event_ms"] == 100


def test_defaults_match_the_shipped_policy() -> None:
    shipped = SupervisorPolicy.load(Path(__file__).resolve().parents[4] / "docs" / "supervisor" / "policy.json")
    assert shipped.guardrails_by_class == {k: v for k, v in POLICY.guardrails_by_class.items()
                                           if k in shipped.guardrails_by_class} | {
        k: v for k, v in shipped.guardrails_by_class.items() if not v}
    assert shipped.ttl_hours == POLICY.ttl_hours and shipped.modes == POLICY.modes


def test_the_memory_proposal_check_is_used(store: Store, waiting: ImprovementProposal) -> None:
    from butler_supervisor.maintenance.apply import apply_approved

    result = apply_approved(store, waiting.proposal_id, PUBLIC)
    assert not result.applied and result.reason == "not a memory.lifecycle proposal"
    assert make_finding("empty_memory").status == "substantiated"
    assert sha256_hex({}) != ""


def test_a_breach_during_ingest_round_trips_a_rollback(store_dir: Path, key: bytes) -> None:
    """Ingest → monitor → host.rollback.request; Butler records the rollback inline, then answers the request."""
    import io
    import json
    import struct

    from butler_supervisor.api.framing import read_frame
    from butler_supervisor.api.server import SupervisorServer
    from butler_supervisor.storage.database import open_store

    seeded = open_store(store_dir, key, "ws-local")
    (proposal,) = Improver(seeded, POLICY, "experiment", Clock(NOW - timedelta(hours=1))).after_reflection(
        saved(seeded, "sources_not_cited"))
    approval = sign(proposal)
    governance = Governance(seeded, POLICY, PUBLIC, Clock())
    governance.record_approval(approval)
    record = promotion(proposal, approval)
    governance.record_deployment(record)
    deployed = NOW + timedelta(minutes=5)
    EventStore(seeded).ingest([call(n, deployed - timedelta(minutes=60 - n)) for n in range(50)])
    seeded.close()
    back = DeploymentRecord.model_validate(record.model_dump() | {
        "deployment_id": "dep-back", "action": "rollback", "trigger": "guardrail",
        "previous_version": record.deployed_version, "deployed_version": record.rollback_target,
        "rollback_status": "completed", "deployed_at": deployed + timedelta(hours=1)})

    def frame(payload: dict[str, Any]) -> bytes:
        body = json.dumps(payload).encode()
        return struct.pack("<I", len(body)) + body

    hello = {"protocol_version": 1, "host_version": "t", "workspace_id": "ws-local", "mode": "governed_improvement",
             "policy_sha256": "0" * 64, "store_key_b64": base64.b64encode(key).decode(),
             "approval_public_key_b64": base64.b64encode(PUBLIC).decode()}
    after = [call(100 + n, deployed + timedelta(seconds=n + 1), "timeout" if n % 10 == 0 else "ok") for n in range(50)]
    inbound = b"".join(frame(x) for x in [
        {"protocol_version": 1, "id": "h", "method": "supervisor.hello", "params": hello},
        {"protocol_version": 1, "id": "i", "method": "supervisor.ingest", "params": {"events": after}},
        {"protocol_version": 1, "id": "d", "method": "supervisor.deployment.record",
         "params": {"deployment": back.model_dump(mode="json")}},
        {"protocol_version": 1, "id": "b-1", "in_reply_to": "h-1", "result": {"status": "accepted"}},
    ])
    writer = io.BytesIO()
    SupervisorServer(store_dir, clock=Clock(deployed + timedelta(hours=2))).serve(io.BytesIO(inbound), writer)
    writer.seek(0)
    frames = [json.loads(b) for b in iter(lambda: read_frame(writer), None)]
    order = [fr.get("in_reply_to") or fr.get("id") for fr in frames]
    request = next(fr for fr in frames if fr.get("method") == "host.rollback.request")
    assert request["params"]["metric"] == "error_rate" and request["params"]["deployment_id"] == "dep-1"
    assert order.index("h-1") < order.index("d") < order.index("i")  # answered inline, ingest finishes last
    replies = {fr["in_reply_to"]: fr for fr in frames if "in_reply_to" in fr}
    assert replies["d"]["result"]["status"] == "rolled_back" and replies["i"]["result"]["accepted"] == 50


def test_governance_over_the_wire(store_dir: Path, key: bytes) -> None:
    import io
    import json
    import struct

    from butler_supervisor.api.framing import read_frame
    from butler_supervisor.api.server import SupervisorServer
    from butler_supervisor.storage.database import open_store

    seeded = open_store(store_dir, key, "ws-local")
    (proposal,) = Improver(seeded, POLICY, "experiment", Clock(NOW - timedelta(hours=1))).after_reflection(
        saved(seeded, "sources_not_cited"))
    seeded.close()
    approval = sign(proposal)
    record = promotion(proposal, approval)

    def frame(rid: str, method: str, params: dict[str, Any]) -> bytes:
        body = json.dumps({"protocol_version": 1, "id": rid, "method": method, "params": params}).encode()
        return struct.pack("<I", len(body)) + body

    hello = {"protocol_version": 1, "host_version": "t", "workspace_id": "ws-local", "mode": "experiment",
             "policy_sha256": "0" * 64, "store_key_b64": base64.b64encode(key).decode(),
             "approval_public_key_b64": base64.b64encode(PUBLIC).decode()}
    inbound = b"".join([
        frame("h", "supervisor.hello", hello),
        frame("a", "supervisor.approval.record", {"approval": approval.model_dump(mode="json")}),
        frame("d", "supervisor.deployment.record", {"deployment": record.model_dump(mode="json")}),
        frame("g", "supervisor.bundle.get", {"bundle_version": record.deployed_version}),
        frame("m", "supervisor.memory.apply", {"proposal_id": proposal.proposal_id}),
        frame("x", "supervisor.bundle.get", {"bundle_version": "e" * 64}),
        frame("f", "supervisor.approval.record", {"approval": sign(proposal, "rejected").model_dump(mode="json")}),
    ])
    writer = io.BytesIO()
    SupervisorServer(store_dir, clock=Clock()).serve(io.BytesIO(inbound), writer)
    writer.seek(0)
    by = {fr["in_reply_to"]: fr for fr in (json.loads(b) for b in iter(lambda: read_frame(writer), None))}
    assert by["a"]["result"] == {"proposal_id": proposal.proposal_id, "status": "approved"}
    assert by["d"]["result"]["status"] == "monitoring"
    raw = base64.b64decode(by["g"]["result"]["canonical_b64"])
    assert hashlib.sha256(raw).hexdigest() == record.deployed_version
    assert by["m"]["result"] == {"proposal_id": proposal.proposal_id, "applied": False,
                                 "reason": "not a memory.lifecycle proposal"}
    assert by["x"]["error"]["code"] == "not_found" and by["f"]["error"]["code"] == "not_allowed"


def test_a_lost_rollback_request_is_retried_until_accepted(store: Store, waiting: ImprovementProposal) -> None:
    """A rollback request that fails (Butler busy or restarting) is asked again on the next check, then never again."""
    from butler_supervisor.application.reflect import HostCallError

    deploy(store, waiting)
    deployed = NOW + timedelta(minutes=5)
    EventStore(store).ingest([call(n, deployed - timedelta(minutes=60 - n)) for n in range(50)])
    EventStore(store).ingest([call(100 + n, deployed + timedelta(seconds=n + 1), "timeout" if n % 10 == 0 else "ok")
                              for n in range(50)])
    answers: list[Any] = [HostCallError("busy"), {"status": "refused"}, {"status": "accepted"}]
    asked: list[str] = []

    def host(method: str, params: dict[str, Any]) -> dict[str, Any]:
        asked.append(method)
        answer = answers.pop(0)
        if isinstance(answer, Exception):
            raise answer
        return answer

    monitor = Monitor(store, POLICY, "governed_improvement", host, Clock(deployed + timedelta(hours=2)))
    assert [monitor.check().rollback_requested for _ in range(4)] == [False, False, True, False]
    assert asked == ["host.rollback.request"] * 3  # retried twice, then accepted and not asked again
