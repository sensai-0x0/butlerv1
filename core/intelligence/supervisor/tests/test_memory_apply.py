"""Approved memory.lifecycle proposals are the only way approved memory changes; each approval is verified here."""

from __future__ import annotations

import base64
import hashlib

import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from sqlalchemy import text

import factories as f
from butler_supervisor.application.proposals import transition
from butler_supervisor.domain.governance import ApprovalDecision
from butler_supervisor.domain.lifecycle import MemoryLifecycle
from butler_supervisor.domain.links import NodeType
from butler_supervisor.domain.loops import DAY_US
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.maintenance.apply import apply_approved, promoted_id
from butler_supervisor.maintenance.fast import hypothesis_id, run_fast
from butler_supervisor.maintenance.maintain import LoopContext
from butler_supervisor.maintenance.phase import proposal_id, run_phase
from butler_supervisor.storage.clock import from_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.memory_search import search
from butler_supervisor.storage.records import RecordStore

L = MemoryLifecycle
HYP = hypothesis_id("find-1")


@pytest.fixture
def signer() -> tuple[Ed25519PrivateKey, bytes]:
    private = Ed25519PrivateKey.generate()
    return private, private.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)


def _ctx(store: Store, clock) -> LoopContext:
    return LoopContext(store=store, clock=clock, now_us=clock(), run_id="loop-test", records=RecordStore(store, clock),
                       links=MemoryLinks(store, clock), since_us=None)


def _proposal(store: Store, clock, kind: str = "memory_promotion", status: str = "substantiated") -> str:
    RecordStore(store, clock).save(Finding.model_validate(f.finding() | {"status": status}))
    run_fast(_ctx(store, clock))
    run_phase(_ctx(store, clock))
    return proposal_id(kind, HYP, 1)


def _approve(store: Store, clock, pid: str, signer, **overrides: object) -> None:
    private, public = signer
    proposal = RecordStore(store).latest(ImprovementProposal, pid)
    now = clock()
    fields = {
        "approval_id": f"appr-{pid[-8:]}", "proposal_id": pid, "proposal_version": proposal.version,
        "approval_class": "memory.lifecycle", "diff_hash": proposal.proposed_diff_hash,
        "reviewer_id": "person:local", "reviewer_role": "owner", "decision": "approved", "rationale": "",
        "decided_at": from_us(now), "expires_at": from_us(now + DAY_US), "authentication_reference": "test_stub",
        "signing_key_id": hashlib.sha256(public).hexdigest(), "signature": f.SIG,
    } | overrides
    unsigned = ApprovalDecision.model_validate(fields)
    signature = base64.b64encode(private.sign(unsigned.signing_payload())).decode()
    if "signature" not in overrides:
        fields["signature"] = signature
    RecordStore(store, clock).add_approval(ApprovalDecision.model_validate(fields))
    if fields["decision"] == "approved":  # as Butler.app records it: the proposal moves to approved
        RecordStore(store, clock).save(transition(proposal, "approved", from_us(now), actor="person"))


def _memory(store: Store, memory_id: str = HYP) -> SupervisorMemoryRecord:
    return RecordStore(store).latest(SupervisorMemoryRecord, memory_id)


def test_signing_key_id_matches_the_vector_pinned_with_swift() -> None:
    from butler_supervisor.maintenance.apply import signing_key_id

    assert signing_key_id(b"\x02" * 32) == "75877bb41d393b5fb8455ce60ecd8dda001d06316496b14dfa7f895656eeca4a"
    with pytest.raises(ValueError, match="32 bytes"):
        signing_key_id(b"short")


def test_an_approved_promotion_creates_semantic_memory(store: Store, clock, signer) -> None:
    pid = _proposal(store, clock)
    _approve(store, clock, pid, signer)
    result = apply_approved(store, pid, signer[1], clock=clock)
    assert result.applied and result.reason == "applied"
    assert _memory(store).effective_lifecycle is L.PROMOTED
    semantic = _memory(store, promoted_id(HYP))
    assert semantic.memory_type.value == "semantic" and semantic.effective_lifecycle is L.ACTIVE
    links = {(x.relation.value, x.source_id, x.target_id) for x in MemoryLinks(store).touching(NodeType.MEMORY, HYP)}
    assert ("promoted_to", HYP, promoted_id(HYP)) in links
    assert [h.memory_id for h in search(store, "procedural memory", clock=lambda: 0)] == [promoted_id(HYP)]
    with store.engine.connect() as connection:
        actions = [r[0] for r in connection.execute(text("SELECT action FROM audit_events"))]
    assert "memory.lifecycle.applied" in actions
    again = apply_approved(store, pid, signer[1], clock=clock)
    assert not again.applied and again.reason == "already applied"
    assert len(RecordStore(store).history(SupervisorMemoryRecord, HYP)) == 2


@pytest.mark.parametrize(("overrides", "reason"), [
    ({"signature": f.SIG}, "signature does not verify"),
    ({"signing_key_id": "f" * 64}, "unknown signing key"),
    ({"decision": "rejected"}, "not approved"),
    ({"diff_hash": "0" * 64}, "the decision is not about this version of the proposal"),
    ({"approval_class": "bundle.low"}, "the decision is not about this version of the proposal"),
])
def test_unverified_approvals_change_nothing(store: Store, clock, signer, overrides, reason) -> None:
    pid = _proposal(store, clock)
    _approve(store, clock, pid, signer, **overrides)
    result = apply_approved(store, pid, signer[1], clock=clock)
    assert not result.applied and reason in result.reason
    assert _memory(store).effective_lifecycle is L.SUPPORTED
    with store.engine.connect() as connection:
        denied = connection.execute(text(
            "SELECT count(*) FROM audit_events WHERE action = 'memory.lifecycle.refused'")).scalar()
    assert denied == 1


def test_expired_and_missing_approvals_are_refused(store: Store, clock, signer) -> None:
    pid = _proposal(store, clock)
    assert apply_approved(store, pid, signer[1], clock=clock).reason == "no approval for this proposal version"
    _approve(store, clock, pid, signer)
    clock.now += 2 * DAY_US
    assert apply_approved(store, pid, signer[1], clock=clock).reason == "the decision is not valid now"


def test_memory_that_moved_after_the_proposal_is_not_changed(store: Store, clock, signer) -> None:
    pid = _proposal(store, clock)
    _approve(store, clock, pid, signer)
    RecordStore(store, clock).save(Finding.model_validate(f.finding() | {"status": "investigating"}))
    run_fast(_ctx(store, clock))
    result = apply_approved(store, pid, signer[1], clock=clock)
    assert not result.applied and result.reason == "memory changed since the proposal"


def test_an_approved_retirement_retires_the_hypothesis(store: Store, clock, signer) -> None:
    RecordStore(store, clock).save(Finding.model_validate(f.finding() | {"status": "identified"}))
    run_fast(_ctx(store, clock))
    RecordStore(store, clock).save(Finding.model_validate(f.finding() | {"status": "resolved"}))
    run_phase(_ctx(store, clock))
    retire = proposal_id("memory_retirement", HYP, 1)
    _approve(store, clock, retire, signer)
    assert apply_approved(store, retire, signer[1], clock=clock).applied
    assert _memory(store).effective_lifecycle is L.RETIRED


def test_an_approved_restructure_supersedes_the_duplicate(store: Store, clock, signer) -> None:
    records = RecordStore(store, clock)
    records.save(Finding.model_validate(f.finding()))
    records.save(Finding.model_validate(f.finding() | {"finding_id": "find-2", "signature": "d" * 64}))
    run_fast(_ctx(store, clock))
    run_phase(_ctx(store, clock))
    duplicate = hypothesis_id("find-2")
    restructure = proposal_id("memory_restructure", duplicate, 1)
    _approve(store, clock, restructure, signer)
    assert apply_approved(store, restructure, signer[1], clock=clock).applied
    assert _memory(store, duplicate).effective_lifecycle is L.SUPERSEDED
    links = {(x.relation.value, x.source_id, x.target_id) for x in MemoryLinks(store).touching(NodeType.MEMORY, HYP)}
    assert ("supersedes", HYP, duplicate) in links


def test_only_memory_lifecycle_proposals_are_applied(store: Store, clock, signer) -> None:
    RecordStore(store, clock).save(ImprovementProposal.model_validate(f.proposal()))
    result = apply_approved(store, "prop-1", signer[1], clock=clock)
    assert not result.applied and result.reason == "not a memory.lifecycle proposal"
    assert apply_approved(store, "prop-missing", signer[1], clock=clock).reason == "no such proposal"
