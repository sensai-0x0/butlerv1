"""Amendments to approved memory reach a person as proposals, and only a verified approval applies them."""

from __future__ import annotations

import base64
import hashlib

import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

import factories as f
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.proposals import transition
from butler_supervisor.domain.amendments import AmendmentStatus
from butler_supervisor.domain.governance import ApprovalDecision
from butler_supervisor.domain.lifecycle import MemoryLifecycle
from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType
from butler_supervisor.domain.loops import DAY_US
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.maintenance.apply import apply_approved
from butler_supervisor.maintenance.maintain import LoopContext, MemAgentHost
from butler_supervisor.maintenance.mem_agent import JUDGE_PROFILE, run_mem_agent
from butler_supervisor.maintenance.phase import amendment_proposal_id, run_phase
from butler_supervisor.storage.amendments import Amendments
from butler_supervisor.storage.clock import from_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.memory_search import search
from butler_supervisor.storage.records import RecordStore

SEM = "sem-1"
NEW = "When a question asks how to do something, search procedural memory before semantic memory."


@pytest.fixture
def signer() -> tuple[Ed25519PrivateKey, bytes]:
    private = Ed25519PrivateKey.generate()
    return private, private.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)


def _host(judge: dict, edit: dict | None = None) -> MemAgentHost:
    def call(method: str, params: dict) -> dict:
        return {"output": judge if params["profile"] == JUDGE_PROFILE else edit, "model": "m"}
    return MemAgentHost(host_call=call, policy=SupervisorPolicy(), mode="reflect")


def _ctx(store: Store, clock, host: MemAgentHost | None = None) -> LoopContext:
    return LoopContext(store=store, clock=clock, now_us=clock(), run_id="loop-test", records=RecordStore(store, clock),
                       links=MemoryLinks(store, clock), since_us=None, host=host)


def _approved_copy(store: Store, clock) -> None:
    RecordStore(store, clock).save(SupervisorMemoryRecord.model_validate(f.memory_record(memory_id=SEM)))
    MemoryLinks(store, clock).add(MemoryLink(relation=LinkRelation.PROMOTED_TO, source_type=NodeType.MEMORY,
                                             source_id="hyp-x", target_type=NodeType.MEMORY, target_id=SEM))


def _amend_approved(store: Store, clock) -> str:
    judge = {"verdicts": [{"memory_id": SEM, "value": 0.3, "action": "amend", "reason": "vague"}]}
    edit = {"memory_id": SEM, "summary": NEW, "expected_value": 0.8, "reason": "states the fix"}
    run_mem_agent(_ctx(store, clock, _host(judge, edit)))
    [amendment] = Amendments(store).for_memory(SEM)
    return amendment.amendment_id


def _approve(store: Store, clock, pid: str, signer) -> None:
    private, public = signer
    proposal = RecordStore(store).latest(ImprovementProposal, pid)
    now = clock()
    fields = {"approval_id": f"appr-{pid[-10:]}", "proposal_id": pid, "proposal_version": proposal.version,
              "approval_class": "memory.lifecycle", "diff_hash": proposal.proposed_diff_hash,
              "reviewer_id": "person:local", "reviewer_role": "owner", "decision": "approved", "rationale": "",
              "decided_at": from_us(now), "expires_at": from_us(now + DAY_US), "authentication_reference": "test_stub",
              "signing_key_id": hashlib.sha256(public).hexdigest(), "signature": f.SIG}
    fields["signature"] = base64.b64encode(private.sign(
        ApprovalDecision.model_validate(fields).signing_payload())).decode()
    RecordStore(store, clock).add_approval(ApprovalDecision.model_validate(fields))
    RecordStore(store, clock).save(transition(proposal, "approved", from_us(now), actor="person"))  # as Butler.app


def test_an_amendment_to_approved_memory_waits_for_touch_id_then_applies(store: Store, clock, signer) -> None:
    _approved_copy(store, clock)
    amendment_id = _amend_approved(store, clock)
    pid = amendment_proposal_id(SEM, amendment_id)
    proposal = RecordStore(store).latest(ImprovementProposal, pid)
    assert proposal.proposal_type == "memory_restructure" and proposal.status == "awaiting_approval"
    assert proposal.proposed_changes[0].path == f"/memory/{SEM}/amendment"
    assert search(store, "procedural", clock=lambda: 0)[0].summary == f.memory_record()["summary"]
    _approve(store, clock, pid, signer)
    result = apply_approved(store, pid, signer[1], clock=clock)
    assert result.applied, result.reason
    assert Amendments(store).latest(amendment_id).status is AmendmentStatus.APPLIED
    assert search(store, "procedural", clock=lambda: 0)[0].summary == NEW
    lifecycle = RecordStore(store).latest(SupervisorMemoryRecord, SEM).effective_lifecycle
    assert lifecycle is MemoryLifecycle.ACTIVE and len(RecordStore(store).history(SupervisorMemoryRecord, SEM)) == 1


def test_withdrawing_from_approved_memory_is_also_a_proposal(store: Store, clock, signer) -> None:
    _approved_copy(store, clock)
    amendment_id = _amend_approved(store, clock)
    pid = amendment_proposal_id(SEM, amendment_id)
    _approve(store, clock, pid, signer)
    apply_approved(store, pid, signer[1], clock=clock)
    worse = {"verdicts": [{"memory_id": SEM, "value": 0.1, "action": "keep", "reason": "the amendment hurt"}]}
    counts = run_mem_agent(_ctx(store, clock, _host(worse)))
    assert counts["withdrawn"] == 0 and counts["proposed"] == 1
    assert Amendments(store).latest(amendment_id).status is AmendmentStatus.APPLIED  # still applied until approved
    withdraw = amendment_proposal_id(SEM, amendment_id, withdraw=True)
    _approve(store, clock, withdraw, signer)
    assert apply_approved(store, withdraw, signer[1], clock=clock).applied
    assert Amendments(store).latest(amendment_id).status is AmendmentStatus.WITHDRAWN
    assert search(store, "procedural", clock=lambda: 0)[0].summary == f.memory_record()["summary"]


def test_a_rejected_proposal_rejects_its_amendment_in_the_next_phase(store: Store, clock) -> None:
    _approved_copy(store, clock)
    amendment_id = _amend_approved(store, clock)
    pid = amendment_proposal_id(SEM, amendment_id)
    records = RecordStore(store, clock)
    proposal = records.latest(ImprovementProposal, pid)
    records.save(transition(proposal, "rejected", proposal.updated_at, actor="person"))
    counts = run_phase(_ctx(store, clock))
    assert counts["amendments_rejected"] == 1
    assert Amendments(store).latest(amendment_id).status is AmendmentStatus.REJECTED


def test_apply_refuses_an_amendment_that_is_no_longer_proposed(store: Store, clock, signer) -> None:
    _approved_copy(store, clock)
    amendment_id = _amend_approved(store, clock)
    pid = amendment_proposal_id(SEM, amendment_id)
    amendment = Amendments(store).latest(amendment_id)
    Amendments(store, clock).save(amendment.model_copy(update={"status": AmendmentStatus.WITHDRAWN}))
    _approve(store, clock, pid, signer)
    result = apply_approved(store, pid, signer[1], clock=clock)
    assert not result.applied and result.reason == "the amendment is no longer proposed"
