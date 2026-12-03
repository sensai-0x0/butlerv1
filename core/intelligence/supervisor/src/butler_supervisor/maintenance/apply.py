"""Apply an approved memory.lifecycle proposal: the only way the Supervisor's approved memory changes.

The Supervisor never approves. Butler.app records an `approval_decisions` row after Touch ID (S7). Before
changing anything, this module verifies that row itself:
- decision "approved", for this proposal's version, approval class and diff hash;
- valid now, and not valid for longer than policy allows for memory.lifecycle;
- the proposal itself moved to `approved` (Butler.app records the decision before asking to apply);
- signed by the known key: `signing_key_id` = SHA-256 of the raw Ed25519 public key from `supervisor.hello`, and
  the Ed25519 signature over `ApprovalDecision.signing_payload()` must verify.
It then checks that the memory row is still at the revision the proposal was drafted against, and that the move is
legal. An amendment must still hash to its id, so the text applied is the text the person approved. Applying
writes new revisions and links (nothing is edited) and one audit entry. Every refusal is audited too, with the
reason; content is never written to the audit trail.
"""

from __future__ import annotations

import json
import re
from dataclasses import dataclass

from sqlalchemy import select

from butler_supervisor.application.governance import approval_problem
from butler_supervisor.application.policy import DEFAULT_TTL_HOURS
from butler_supervisor.domain.amendments import AmendmentStatus, amendment_content_id
from butler_supervisor.domain.governance import ApprovalDecision, signing_key_id  # noqa: F401  (re-exported; shared with Swift, S7)
from butler_supervisor.domain.lifecycle import MemoryLifecycle, can_move
from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType
from butler_supervisor.domain.memory import MemoryType, SourceRecord, SupervisorMemoryRecord
from butler_supervisor.domain.primitives import ActorType, EpistemicStatus, sha256_hex
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.maintenance.fast import HYPOTHESIS_TTL_US
from butler_supervisor.storage.amendments import Amendments
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.clock import Clock, from_us, system_clock
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES

MEMORY_CLASS = "memory.lifecycle"
_OP = re.compile(r"^/memory/([A-Za-z0-9_.-]{1,64})/(lifecycle|promote_as|superseded_by|amendment|withdraw_amendment)$")
_PROMOTABLE = {"semantic": MemoryType.SEMANTIC, "procedural": MemoryType.PROCEDURAL}


@dataclass(frozen=True)
class ApplyResult:
    proposal_id: str
    applied: bool
    reason: str


@dataclass(frozen=True)
class _Plan:
    memory_id: str
    target: MemoryLifecycle | None
    promote_as: MemoryType | None
    superseded_by: str | None
    amendment: tuple[str, str] | None = None  # (operation, amendment id)


def promoted_id(memory_id: str) -> str:
    return "sem-" + sha256_hex(memory_id)[:32]


def _approval(store: Store, proposal: ImprovementProposal) -> ApprovalDecision | None:
    table = TABLES["approval_decisions"]
    query = (select(table.c.record_json)
             .where(table.c.proposal_id == proposal.proposal_id, table.c.proposal_version == proposal.version)
             .order_by(table.c.decided_at_us.desc()).limit(1))
    with store.connect() as connection:
        row = connection.execute(query).scalar()
    return None if row is None else ApprovalDecision.model_validate(json.loads(row))


def verify_approval(approval: ApprovalDecision, proposal: ImprovementProposal, public_key: bytes, now_us: int,
                    ttl_hours: int = DEFAULT_TTL_HOURS[MEMORY_CLASS]) -> str | None:
    """None when the approval authorises this exact proposal now; otherwise the reason it does not.

    The same checks Butler.app's decision passed when it was recorded (`application.governance`), run again at
    apply time, plus: the decision approves, and the proposal has moved to `approved`.
    """
    if approval.decision != "approved":
        return "not approved"
    if approval.approval_class != MEMORY_CLASS:
        return "the decision is not about this version of the proposal"
    if proposal.status != "approved":
        return f"a {proposal.status} proposal has not been approved"
    as_awaiting = proposal.model_copy(update={"status": "awaiting_approval"})  # the state it was decided in
    return approval_problem(approval, as_awaiting, public_key, now_us, ttl_hours)


def _plan(proposal: ImprovementProposal) -> _Plan | None:
    memory_id, target, promote_as, superseded_by, amendment = None, None, None, None, None
    for change in proposal.proposed_changes:
        match = _OP.match(change.path)
        if match is None or (memory_id is not None and match.group(1) != memory_id):
            return None
        memory_id, field = match.groups()
        if field == "lifecycle" and change.op == "replace" and change.value in MemoryLifecycle._value2member_map_:
            target = MemoryLifecycle(change.value)
        elif field == "promote_as" and change.value in _PROMOTABLE:
            promote_as = _PROMOTABLE[change.value]
        elif field == "superseded_by" and isinstance(change.value, str):
            superseded_by = change.value
        elif field in ("amendment", "withdraw_amendment") and isinstance(change.value, str):
            amendment = (field, change.value)
        else:
            return None
    if memory_id is None or (target is None and amendment is None):
        return None
    return _Plan(memory_id, target, promote_as, superseded_by, amendment)


class MemoryChanges:
    def __init__(self, store: Store, public_key: bytes, clock: Clock = system_clock,
                 ttl_hours: int = DEFAULT_TTL_HOURS[MEMORY_CLASS]) -> None:
        self._store = store
        self._key = public_key
        self._ttl_hours = ttl_hours
        self._clock = clock
        self._records = RecordStore(store, clock)
        self._links = MemoryLinks(store, clock)
        self._audit = AuditLog(store, clock)

    def apply(self, proposal_id: str) -> ApplyResult:
        proposal = self._records.latest(ImprovementProposal, proposal_id)
        if proposal is None:
            return ApplyResult(proposal_id, False, "no such proposal")
        if proposal.approval_class != MEMORY_CLASS:
            return ApplyResult(proposal_id, False, "not a memory.lifecycle proposal")
        if self._already_applied(proposal_id):
            return ApplyResult(proposal_id, False, "already applied")
        approval = _approval(self._store, proposal)
        reason = ("no approval for this proposal version" if approval is None
                  else verify_approval(approval, proposal, self._key, self._clock(), self._ttl_hours))
        plan = _plan(proposal) if reason is None else None
        if reason is None and plan is None:
            reason = "proposal changes are not a memory lifecycle change"
        if reason is None:
            reason = self._check_memory(proposal, plan)
        if reason is not None:
            return self._refuse(proposal_id, reason)
        with self._store.unit_of_work():  # every revision, link and the audit entry commit together
            self._write(proposal, plan, approval)
        return ApplyResult(proposal_id, True, "applied")

    def _already_applied(self, proposal_id: str) -> bool:
        table = TABLES["audit_events"]
        query = select(table.c.audit_id).where(table.c.action == "memory.lifecycle.applied",
                                               table.c.target_id == proposal_id).limit(1)
        with self._store.connect() as connection:
            return connection.execute(query).first() is not None

    def _check_memory(self, proposal: ImprovementProposal, plan: _Plan) -> str | None:
        history = self._records.history(SupervisorMemoryRecord, plan.memory_id)
        if not history:
            return "memory row not found"
        if proposal.baseline_versions.get("memory") != f"{plan.memory_id}.r{len(history)}":
            return "memory changed since the proposal"
        current = history[-1]
        if plan.target is not None and not can_move(current.memory_type, current.effective_lifecycle, plan.target):
            return "this lifecycle move is not allowed"
        return self._check_amendment(plan) if plan.amendment else None

    def _check_amendment(self, plan: _Plan) -> str | None:
        operation, amendment_id = plan.amendment
        amendment = Amendments(self._store).latest(amendment_id)
        if amendment is None or amendment.memory_id != plan.memory_id:
            return "the amendment is not for this memory"
        if amendment_content_id(amendment) != amendment_id:
            return "the amendment text is not what was approved"
        wanted = AmendmentStatus.PROPOSED if operation == "amendment" else AmendmentStatus.APPLIED
        if amendment.status is not wanted:
            return "the amendment is no longer proposed" if operation == "amendment" else \
                "the amendment is not applied"
        return None

    def _refuse(self, proposal_id: str, reason: str) -> ApplyResult:
        with self._store.begin() as connection:
            self._audit.append(connection, actor_id="supervisor", actor_type=ActorType.SUPERVISOR,
                               action="memory.lifecycle.refused", target_type="improvement_proposals",
                               target_id=proposal_id, correlation_id=proposal_id, outcome="denied", reason=reason)
        return ApplyResult(proposal_id, False, reason)

    def _link(self, relation: LinkRelation, source: tuple[NodeType, str], target: tuple[NodeType, str]) -> None:
        self._links.add(MemoryLink(relation=relation, source_type=source[0], source_id=source[1],
                                   target_type=target[0], target_id=target[1]))

    def _promote(self, current: SupervisorMemoryRecord, as_type: MemoryType) -> None:
        semantic_id = promoted_id(current.memory_id)
        if self._records.latest(SupervisorMemoryRecord, semantic_id) is None:
            self._records.save(SupervisorMemoryRecord(
                memory_id=semantic_id, workspace_id=self._store.workspace_id, memory_type=as_type,
                epistemic_status=EpistemicStatus.INFERRED, title=current.title, summary=current.summary,
                confidence=current.confidence, confidence_rationale=current.confidence_rationale,
                evidence=current.evidence, source_record=SourceRecord(
                    record_type=current.source_record.record_type, record_id=current.source_record.record_id),
                inspected_versions=current.inspected_versions, created_at=from_us(self._clock()),
                lifecycle=MemoryLifecycle.ACTIVE))
        self._link(LinkRelation.PROMOTED_TO, (NodeType.MEMORY, current.memory_id), (NodeType.MEMORY, semantic_id))
        if current.source_record.record_type in ("finding", "reflection"):
            self._link(LinkRelation.DERIVED_FROM, (NodeType.MEMORY, semantic_id),
                       (NodeType(current.source_record.record_type), current.source_record.record_id))

    def _write(self, proposal: ImprovementProposal, plan: _Plan, approval: ApprovalDecision) -> None:
        current = self._records.latest(SupervisorMemoryRecord, plan.memory_id)
        if plan.promote_as is not None:
            self._promote(current, plan.promote_as)
        if plan.superseded_by is not None:
            self._link(LinkRelation.SUPERSEDES, (NodeType.MEMORY, plan.superseded_by),
                       (NodeType.MEMORY, plan.memory_id))
        if plan.amendment is not None:
            operation, amendment_id = plan.amendment
            store = Amendments(self._store, self._clock)
            status = AmendmentStatus.APPLIED if operation == "amendment" else AmendmentStatus.WITHDRAWN
            store.save(store.latest(amendment_id).model_copy(update={"status": status}),
                       correlation_id=proposal.proposal_id)
        if plan.target is not None:
            now = self._clock()
            update: dict[str, object] = {"lifecycle": plan.target, "created_at": from_us(now)}
            if current.memory_type is MemoryType.HYPOTHESIS:
                update["expires_at"] = from_us(now + HYPOTHESIS_TTL_US)  # hypotheses always carry an expiry
            revision = SupervisorMemoryRecord.model_validate(current.model_copy(update=update).model_dump())
            self._records.save(revision, correlation_id=proposal.proposal_id)
        with self._store.begin() as connection:
            self._audit.append(connection, actor_id="supervisor", actor_type=ActorType.SUPERVISOR,
                               action="memory.lifecycle.applied", target_type="improvement_proposals",
                               target_id=proposal.proposal_id, correlation_id=approval.approval_id,
                               reason=f"{(plan.target.value if plan.target else plan.amendment[0])} "
                                      f"by approval {approval.approval_id}"[:200],
                               after_hash=proposal.proposed_diff_hash)


def apply_approved(store: Store, proposal_id: str, public_key: bytes, *, clock: Clock = system_clock,
                   ttl_hours: int = DEFAULT_TTL_HOURS[MEMORY_CLASS]) -> ApplyResult:
    """`ttl_hours` is policy's longest allowed approval for memory.lifecycle (the server passes its policy's)."""
    return MemoryChanges(store, public_key, clock, ttl_hours).apply(proposal_id)
