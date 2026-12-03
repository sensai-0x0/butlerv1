"""Fixes for the S9 review's maintenance gaps (SUPERVISOR.md §9, "Binding"):
- apply checks the approval's lifetime against policy and that the person actually approved the proposal;
- an amendment's id is the hash of its content, so an approval of the id is an approval of the text;
- a phase loop rerun after a crash does not stack a second amendment on the same memory;
- amendments record the prompt versions that wrote them.
"""

from __future__ import annotations

import base64
import hashlib

import pytest
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

import factories as f
from butler_supervisor.application.bundles import baseline
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.proposals import transition
from butler_supervisor.domain.amendments import amendment_content_id
from butler_supervisor.domain.governance import ApprovalDecision
from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType
from butler_supervisor.domain.loops import DAY_US
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.maintenance.apply import apply_approved
from butler_supervisor.maintenance.maintain import LoopContext, MemAgentHost
from butler_supervisor.maintenance.mem_agent import JUDGE_PROFILE, run_mem_agent
from butler_supervisor.maintenance.phase import amendment_proposal_id
from butler_supervisor.storage.amendments import Amendments
from butler_supervisor.storage.clock import from_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.records import RecordStore

SEM = "sem-approved"
HOUR_US = 3_600_000_000


@pytest.fixture
def signer() -> tuple[Ed25519PrivateKey, bytes]:
    private = Ed25519PrivateKey.generate()
    return private, private.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)


def _host(summary: str = "Search procedural memory first for how-to questions.") -> MemAgentHost:
    judge = {"verdicts": [{"memory_id": SEM, "value": 0.3, "action": "amend", "reason": "vague"}]}
    edit = {"memory_id": SEM, "summary": summary, "expected_value": 0.8, "reason": "states the fix"}

    def call(method: str, params: dict) -> dict:
        return {"output": judge if params["profile"] == JUDGE_PROFILE else edit, "model": "m"}
    return MemAgentHost(host_call=call, policy=SupervisorPolicy(), mode="reflect")


def _ctx(store: Store, clock, host: MemAgentHost, run_id: str = "loop-1") -> LoopContext:
    return LoopContext(store=store, clock=clock, now_us=clock(), run_id=run_id, records=RecordStore(store, clock),
                       links=MemoryLinks(store, clock), since_us=None, host=host)


def _approved_memory_with_amendment(store: Store, clock) -> tuple[str, str]:
    RecordStore(store, clock).save(SupervisorMemoryRecord.model_validate(f.memory_record(memory_id=SEM)))
    MemoryLinks(store, clock).add(MemoryLink(relation=LinkRelation.PROMOTED_TO, source_type=NodeType.MEMORY,
                                             source_id="hyp-x", target_type=NodeType.MEMORY, target_id=SEM))
    run_mem_agent(_ctx(store, clock, _host()))
    [amendment] = Amendments(store).for_memory(SEM)
    return amendment.amendment_id, amendment_proposal_id(SEM, amendment.amendment_id)


def _approve(store: Store, clock, pid: str, signer, *, lifetime_us: int = DAY_US, move: bool = True) -> None:
    """What Butler.app does after Touch ID: a signed decision, and the proposal moved to approved."""
    private, public = signer
    records = RecordStore(store, clock)
    proposal = records.latest(ImprovementProposal, pid)
    now = clock()
    fields = {"approval_id": f"appr-{pid[-10:]}", "proposal_id": pid, "proposal_version": proposal.version,
              "approval_class": "memory.lifecycle", "diff_hash": proposal.proposed_diff_hash,
              "reviewer_id": "person:local", "reviewer_role": "owner", "decision": "approved", "rationale": "",
              "decided_at": from_us(now), "expires_at": from_us(now + lifetime_us),
              "authentication_reference": "test_stub", "signing_key_id": hashlib.sha256(public).hexdigest(),
              "signature": f.SIG}
    fields["signature"] = base64.b64encode(private.sign(
        ApprovalDecision.model_validate(fields).signing_payload())).decode()
    records.add_approval(ApprovalDecision.model_validate(fields))
    if move:
        records.save(transition(proposal, "approved", from_us(now), actor="person"))


def test_apply_refuses_an_approval_valid_for_longer_than_policy_allows(store: Store, clock, signer) -> None:
    _, pid = _approved_memory_with_amendment(store, clock)
    _approve(store, clock, pid, signer, lifetime_us=48 * HOUR_US)  # policy: 24 h for memory.lifecycle
    result = apply_approved(store, pid, signer[1], clock=clock)
    assert not result.applied and result.reason == "the decision is valid for longer than policy allows"


def test_apply_refuses_a_proposal_the_person_has_not_approved(store: Store, clock, signer) -> None:
    _, pid = _approved_memory_with_amendment(store, clock)
    _approve(store, clock, pid, signer, move=False)  # a signed row, but the proposal never moved to approved
    result = apply_approved(store, pid, signer[1], clock=clock)
    assert not result.applied and result.reason == "a awaiting_approval proposal has not been approved"


def test_an_amendment_id_is_the_hash_of_its_content(store: Store, clock) -> None:
    amendment_id, _ = _approved_memory_with_amendment(store, clock)
    assert amendment_id == amendment_content_id(Amendments(store).latest(amendment_id))


def test_apply_refuses_an_amendment_whose_text_changed_after_approval(store: Store, clock, signer) -> None:
    amendment_id, pid = _approved_memory_with_amendment(store, clock)
    amendments = Amendments(store, clock)
    original = amendments.latest(amendment_id)
    amendments.save(original.model_copy(update={"summary": "Something the person never saw."}))
    _approve(store, clock, pid, signer)
    result = apply_approved(store, pid, signer[1], clock=clock)
    assert not result.applied and result.reason == "the amendment text is not what was approved"


def test_a_rerun_after_a_crash_does_not_stack_a_second_amendment(store: Store, clock) -> None:
    _approved_memory_with_amendment(store, clock)
    clock.now += HOUR_US  # the phase run crashed; the next prune reruns the epoch with a new run id
    counts = run_mem_agent(_ctx(store, clock, _host(summary="A different rewrite of the same memory."), "loop-2"))
    assert counts["already_amended"] == 1
    assert len(Amendments(store).for_memory(SEM)) == 1


def test_amendments_record_the_prompt_versions_that_wrote_them(store: Store, clock) -> None:
    amendment_id, _ = _approved_memory_with_amendment(store, clock)
    versions = baseline().prompt_versions
    expected = f"{versions['memoryjudge']}+{versions['memoryedit']}"
    assert Amendments(store).latest(amendment_id).author.prompt_version == expected == "memoryjudge-v1+memoryedit-v1"
