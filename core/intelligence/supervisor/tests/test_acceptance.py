"""S9 slice acceptance: the whole governed loop, end to end, through the real `butler-supervisor-serve` process.

observe → reflect → find → propose → experiment → approve → promote → monitor → roll back → audit → restore.

The test plays Butler.app: it speaks the stdio protocol, answers `host.model.generate` with the real
`butler_runtime` IntelligenceService and the fake provider (no network), signs approvals with an Ed25519 key only it
holds, and records deployments and the rollback the Supervisor asks for. Nothing is seeded into the store directly:
every record comes from ingested shape-only events and the Supervisor's own steps. It also proves the negative:
without a valid approval nothing can be promoted.
"""

from __future__ import annotations

import asyncio
import base64
import hashlib
import json
import struct
import subprocess
import sys
from collections.abc import Callable
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

from butler_runtime.api.messages import ModelRequest
from butler_runtime.providers.base import CapabilityRegistry
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.runtime.behaviour import default_behaviour, from_document, merge_profiles
from butler_runtime.runtime.intelligence import IntelligenceService
from butler_runtime.runtime.model_router import DEFAULT_PROFILES, FAKE_TIERS, ModelRouter
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

import factories as f
from butler_supervisor.application.bundles import baseline
from butler_supervisor.application.experiments import ReplayHost
from butler_supervisor.domain.governance import ApprovalDecision, DeploymentRecord, signing_key_id
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.ops import backup, restore
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.database import open_store

POLICY_FILE = Path(__file__).resolve().parents[4] / "docs" / "supervisor" / "policy.json"
APPROVER = Ed25519PrivateKey.generate()
PUBLIC = APPROVER.public_key().public_bytes_raw()
NOW = datetime.now(UTC).replace(microsecond=0)
DEPLOYED = NOW - timedelta(minutes=30)


def stamp(at: datetime) -> str:
    return at.isoformat().replace("+00:00", "Z")


def event(eid: str, event_type: str, at: datetime, session: str, **payload: Any) -> dict[str, Any]:
    body = f.PAYLOADS[event_type] | payload
    return f.envelope(event_type, body, event_id=eid, occurred_at=stamp(at), recorded_at=stamp(at),
                      objects=[{"object_type": "session", "object_id": session}], correlation_id=f"corr-{session}")


def procedural_session(session: str, start: datetime) -> list[dict[str, Any]]:
    """The seeded recurring failure: procedural questions whose memory searches come back empty."""
    out = []
    for n in range(3):
        at = start + timedelta(seconds=10 * n)
        out.append(event(f"evt-{session}-call-{n}", "model.call", at, session))
        out.append(event(f"evt-{session}-search-{n}", "memory.search", at + timedelta(seconds=1), session,
                         tiers_requested=["semantic"], returned={}))
    return out


def calls(prefix: str, start: datetime, failing_every: int | None = None) -> list[dict[str, Any]]:
    out = []
    for n in range(50):
        failed = failing_every is not None and n % failing_every == 0
        extra = {"outcome": "timeout", "error_code": "timeout"} if failed else {}
        out.append(event(f"evt-{prefix}-{n}", "model.call", start + timedelta(seconds=n), f"sess-{prefix}", **extra))
    return out


# --- Butler.app, played by the test ----------------------------------------------------------------------------

def runtime_service(bundle_document: dict[str, Any] | None) -> IntelligenceService:
    behaviour = from_document(bundle_document) if bundle_document else default_behaviour()
    router = ModelRouter(merge_profiles(dict(DEFAULT_PROFILES), behaviour.profiles),
                         CapabilityRegistry({"fake": FakeProvider()}), tiers=FAKE_TIERS, behaviour=behaviour)
    return IntelligenceService(router)


def generate(service: IntelligenceService, profile: str, text: str,
             schema: dict[str, Any] | None = None) -> Any:
    request = ModelRequest.model_validate({
        "requestId": f"acc-{hashlib.sha256(text.encode()).hexdigest()[:12]}", "modelProfile": profile,
        "messages": [{"role": "user", "content": [{"type": "text", "text": text}]}],
        **({"responseSchema": schema} if schema else {}),
        "metadata": {"useContext": False, "includeSensitive": False, "supervision": "none"}})
    host = ReplayHost({"id": "acc", "memory": []})
    return asyncio.run(service.generate(request, host))


class Butler:
    """The host side of the Supervisor's stdio protocol, as SupervisorClient and SupervisorHostHandler do it."""

    def __init__(self, store_dir: Path, log: Path) -> None:
        command = [sys.executable, "-c", "import sys; from butler_supervisor.cli import serve; sys.exit(serve())",
                   "--dir", str(store_dir), "--policy", str(POLICY_FILE)]
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                        stderr=log.open("wb"), cwd=store_dir.parent)
        self.counter = 0
        self.service = runtime_service(None)
        self.host_calls: list[str] = []
        self.on_rollback: Callable[[dict[str, Any]], None] | None = None

    def _send(self, payload: dict[str, Any]) -> None:
        body = json.dumps(payload).encode()
        assert self.process.stdin is not None
        self.process.stdin.write(struct.pack("<I", len(body)) + body)
        self.process.stdin.flush()

    def _read(self) -> dict[str, Any]:
        assert self.process.stdout is not None
        header = self.process.stdout.read(4)
        assert len(header) == 4, "the Supervisor closed its output"
        (length,) = struct.unpack("<I", header)
        return json.loads(self.process.stdout.read(length))

    def call(self, method: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
        """One request; host calls that arrive while it runs are answered inline. Returns the whole reply."""
        self.counter += 1
        rid = f"b-{self.counter}"
        self._send({"protocol_version": 1, "id": rid, "method": method, "params": params or {}})
        while True:
            frame = self._read()
            if frame.get("in_reply_to") == rid:
                return frame
            if "method" in frame:
                self._answer(frame)

    def ok(self, method: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
        reply = self.call(method, params)
        assert "result" in reply, reply.get("error")
        return reply["result"]

    def _answer(self, request: dict[str, Any]) -> None:
        method, params = request["method"], request["params"]
        self.host_calls.append(f"{method}:{params.get('profile', '')}")
        if method == "host.model.generate":
            assert params["profile"].startswith("supervise.")
            response = generate(self.service, params["profile"], json.dumps(params["evidence"], sort_keys=True),
                                params["response_schema"])
            result = {"output": response.structured_output, "model": response.model, "model_tier": response.tier,
                      "input_tokens": response.usage.input_tokens, "output_tokens": response.usage.output_tokens}
        elif method == "host.rollback.request" and self.on_rollback is not None:
            self.on_rollback(params)
            result = {"status": "accepted"}
        else:
            self._send({"protocol_version": 1, "id": f"e-{request['id']}", "in_reply_to": request["id"],
                        "error": {"code": "not_allowed", "message": "not served", "retryable": False}})
            return
        self._send({"protocol_version": 1, "id": f"r-{request['id']}", "in_reply_to": request["id"],
                    "result": result})

    def close(self) -> int:
        self.call("supervisor.shutdown")
        assert self.process.stdin is not None
        self.process.stdin.close()
        return self.process.wait(timeout=30)


def sign(proposal: ImprovementProposal, decided: datetime, key: Ed25519PrivateKey = APPROVER) -> ApprovalDecision:
    """What SupervisorApprovalSigner does after LocalAuthentication (here: the test stub)."""
    public = key.public_key().public_bytes_raw()
    unsigned = ApprovalDecision.model_validate({
        "approval_id": f"apr-{proposal.proposal_id[-12:]}", "proposal_id": proposal.proposal_id,
        "proposal_version": proposal.version, "approval_class": proposal.approval_class,
        "diff_hash": proposal.proposed_diff_hash, "reviewer_id": "person:local", "reviewer_role": "owner",
        "decision": "approved", "rationale": "Procedures should be in reach for chat.", "decided_at": decided,
        "expires_at": decided + timedelta(hours=24), "authentication_reference": "test_stub",
        "signing_key_id": signing_key_id(public), "signature": "A" * 86 + "==", "workspace_id": f.WS})
    signature = base64.b64encode(key.sign(unsigned.signing_payload())).decode()
    return unsigned.model_copy(update={"signature": signature})


def deployment(proposal: ImprovementProposal, approval: ApprovalDecision, deployment_id: str,
               **overrides: Any) -> DeploymentRecord:
    base = baseline().version()
    return DeploymentRecord.model_validate({
        "deployment_id": deployment_id, "workspace_id": f.WS, "proposal_id": proposal.proposal_id,
        "proposal_version": proposal.version, "approval_id": approval.approval_id,
        "approved_diff_hash": approval.diff_hash, "action": "promote", "trigger": "approval",
        "previous_version": base, "deployed_version": proposal.candidate_bundle_version, "deployed_by": "butler_app",
        "deployed_at": DEPLOYED, "health_status": "pending", "rollback_target": base} | overrides)


def state(store_dir: Path, key: bytes) -> dict[str, Any]:
    """What must survive a backup and restore: tables' row counts and the audit chain's head."""
    from sqlalchemy import func, select

    from butler_supervisor.storage.schema import TABLES

    store = open_store(store_dir, key, f.WS)
    try:
        with store.engine.connect() as connection:
            counts = {name: connection.execute(select(func.count()).select_from(table)).scalar_one()
                      for name, table in sorted(TABLES.items())}
        report = AuditLog(store).verify()
        return {"counts": counts, "audit_ok": report.ok, "audit": report}
    finally:
        store.close()


def test_the_governed_loop_end_to_end(tmp_path: Path, key: bytes) -> None:
    store_dir = tmp_path / "supervisor"
    butler = Butler(store_dir, tmp_path / "serve.log")
    try:
        hello = {"protocol_version": 1, "host_version": "acceptance", "workspace_id": f.WS,
                 "mode": "governed_improvement",
                 "policy_sha256": hashlib.sha256(POLICY_FILE.read_bytes()).hexdigest(),
                 "store_key_b64": base64.b64encode(key).decode(),
                 "approval_public_key_b64": base64.b64encode(PUBLIC).decode()}
        assert butler.ok("supervisor.hello", hello)["protocol_version"] == 1

        # 1-2. Observe: two sessions with the same recurring failure.
        first, second = procedural_session("sess-p1", NOW - timedelta(hours=3)), \
            procedural_session("sess-p2", NOW - timedelta(hours=2))
        assert butler.ok("supervisor.ingest", {"events": first + second})["accepted"] == 12
        assert butler.ok("supervisor.ingest", {"events": first[:2]})["duplicates"] == 2  # at-least-once delivery

        # 3-4. Reflect on each session (through the runtime); the second substantiates the finding.
        assert butler.ok("supervisor.reflect", {"scope": "session", "scope_id": "sess-p1"})["reflection_id"]
        assert butler.ok("supervisor.reflect", {"scope": "session", "scope_id": "sess-p2"})["reflection_id"]
        assert butler.host_calls.count("host.model.generate:supervise.reflect") == 2

        # 5-6. A proposal was drafted from the substantiated finding and its experiment passed.
        listed = butler.ok("supervisor.proposals.list", {"status": "awaiting_approval"})["proposals"]
        assert len(listed) == 1
        shown = butler.ok("supervisor.proposal.show", {"proposal_id": listed[0]["proposal_id"]})
        proposal = ImprovementProposal.model_validate(shown["proposal"])
        assert proposal.proposal_type == "retrieval_update" and proposal.approval_class == "bundle.low"
        assert [f_["status"] for f_ in shown["findings"]] == ["substantiated"]
        (run,) = shown["experiments"]
        assert run["result"] == "passed" and not run["regressions"]
        assert run["candidate_metrics"]["retrieval.recall"] > run["baseline_metrics"]["retrieval.recall"]

        # No approval, no promotion: an unapproved or forged promotion is refused and nothing changes.
        forged = sign(proposal, NOW - timedelta(minutes=40), key=Ed25519PrivateKey.generate())
        assert butler.call("supervisor.deployment.record",
                           {"deployment": deployment(proposal, forged, "dep-early").model_dump(mode="json")})["error"]
        assert butler.call("supervisor.approval.record", {"approval": forged.model_dump(mode="json")})["error"]
        assert butler.call("supervisor.bundle.get", {"bundle_version": baseline().version()})["result"]

        # 7. Approve: signed by the key only Butler.app holds, bound to this version and diff.
        approval = sign(proposal, NOW - timedelta(minutes=40))
        assert butler.ok("supervisor.approval.record",
                         {"approval": approval.model_dump(mode="json")})["status"] == "approved"

        # 8. Promote: Butler.app fetches and re-hashes the bundle, restarts the runtime with it, records it.
        promoted = deployment(proposal, approval, "dep-1")
        assert butler.ok("supervisor.deployment.record",
                         {"deployment": promoted.model_dump(mode="json")})["status"] == "monitoring"
        raw = base64.b64decode(butler.ok("supervisor.bundle.get",
                                         {"bundle_version": promoted.deployed_version})["canonical_b64"])
        assert hashlib.sha256(raw).hexdigest() == promoted.deployed_version
        before = generate(runtime_service(None), "chat.default", "How do I file expenses?")
        after = generate(runtime_service(json.loads(raw)), "chat.default", "How do I file expenses?")
        assert before.bundle_version == baseline().version() and after.bundle_version == promoted.deployed_version

        # 9. Monitor: a guardrail breach after the promotion makes the Supervisor ask for the pre-authorised
        # rollback, which Butler.app performs and records while the request is open.
        rollbacks: list[dict[str, Any]] = []

        def roll_back(params: dict[str, Any]) -> None:
            rollbacks.append(params)
            back = promoted.model_copy(update={
                "deployment_id": "dep-back", "action": "rollback", "trigger": "guardrail",
                "previous_version": promoted.deployed_version, "deployed_version": promoted.rollback_target,
                "rollback_status": "completed", "deployed_at": DEPLOYED + timedelta(minutes=10)})
            record = DeploymentRecord.model_validate(back.model_dump())
            assert butler.ok("supervisor.deployment.record",
                             {"deployment": record.model_dump(mode="json")})["status"] == "rolled_back"

        butler.on_rollback = roll_back
        assert butler.ok("supervisor.ingest", {"events": calls("before", DEPLOYED - timedelta(minutes=60))})
        assert not rollbacks  # nothing after the promotion yet: pending
        assert butler.ok("supervisor.ingest", {"events": calls("after", DEPLOYED + timedelta(seconds=1), 10)})
        assert len(rollbacks) == 1 and rollbacks[0]["metric"] == "error_rate"
        assert rollbacks[0]["deployment_id"] == "dep-1"
        final = butler.ok("supervisor.proposal.show", {"proposal_id": proposal.proposal_id})["proposal"]
        assert final["status"] == "rolled_back"
        status = butler.ok("supervisor.status")
        assert status["dead_letters"] == 0
        assert butler.close() == 0
    finally:
        if butler.process.poll() is None:
            butler.process.kill()

    # 10. The audit chain verifies over everything that happened.
    recorded = state(store_dir, key)
    assert recorded["audit_ok"], recorded["audit"]

    # 11. Backup, then restore into a fresh directory: the same state comes back.
    store = open_store(store_dir, key, f.WS)
    try:
        sealed = backup(store)
    finally:
        store.close()
    restored_dir = tmp_path / "restored"
    restore(sealed, restored_dir, key, f.WS)
    again = state(restored_dir, key)
    assert again["counts"] == recorded["counts"] and again["audit_ok"]
    assert again["audit"] == recorded["audit"]
