"""mem_agent: the phase epoch's value review of the Supervisor's own memory (ADR-0027, plans/supervisor/MEM_AGENT.md).

1. Select memory touched in this phase window: its latest revision is newer than the last phase run. Normative
   mirrors and memory that is gone (expired, retired, superseded, rejected) are left out.
2. Judge: one `supervise.memory_judge` call (deep tier, Opus) scores each memory's value and says keep, amend,
   merge or retire.
3. Edit: for each "amend" verdict, one `supervise.memory_edit` call (Sonnet) drafts new text. The edit becomes an
   amendment overlay. The original revision is never touched. Unapproved memory is amended at once; approved
   memory (promoted, or a promoted copy) gets a `proposed` amendment that waits for a person.
4. A memory judged worse than before its latest applied amendment has that amendment withdrawn.
5. "retire" and "merge" verdicts become memory.lifecycle proposals for a person.

Every model call goes through Butler.app (`host.model.generate`), needs the policy's `model_call` permission, and
is recorded against the shared daily budget before it is made. Model output is untrusted: anything that does not
parse exactly is dropped and changes nothing.
"""

from __future__ import annotations

from typing import Any

from butler_supervisor.application.reflect import MODEL_CALL_ACTION, HostCallError, Reflector
from butler_supervisor.domain.amendments import (
    EDIT_SCHEMA,
    JUDGE_SCHEMA,
    AmendmentAuthor,
    AmendmentStatus,
    JudgeVerdict,
    MemoryAmendment,
    parse_edit,
    parse_verdicts,
)
from butler_supervisor.domain.lifecycle import MemoryLifecycle
from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType
from butler_supervisor.domain.memory import MemoryType, SupervisorMemoryRecord
from butler_supervisor.domain.primitives import ActorType, sha256_hex
from butler_supervisor.domain.proposals import ChangeOp
from butler_supervisor.maintenance.maintain import LoopContext
from butler_supervisor.maintenance.phase import GONE, Row, _draft, _set, amendment_proposal_id
from butler_supervisor.maintenance.queries import latest_memory
from butler_supervisor.storage.amendments import Amendments
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.clock import from_us, to_us

JUDGE_PROFILE = "supervise.memory_judge"  # deep tier: Opus 5.5, high effort
EDIT_PROFILE = "supervise.memory_edit"  # pinned: Sonnet 5.5
PROMPT_VERSION = "supervise-v1"
MAX_REVIEW = 20  # memories per judge call
MAX_EDITS = 3  # editor calls per epoch
PERMISSIONS = ("model_call", "write_supervisor_memory", "create_proposals")


def _approved(record: SupervisorMemoryRecord, ctx: LoopContext) -> bool:
    if record.effective_lifecycle is MemoryLifecycle.PROMOTED:
        return True
    return any(x.relation is LinkRelation.PROMOTED_TO for x in ctx.links.to_node(NodeType.MEMORY, record.memory_id))


def _touched_us(record: SupervisorMemoryRecord, amendments: Amendments) -> int:
    """When the memory last changed: its latest revision or its latest amendment, whichever is newer."""
    changed = [to_us(a.created_at) for a in amendments.for_memory(record.memory_id)]
    return max([to_us(record.created_at), *changed])


def _window(ctx: LoopContext, amendments: Amendments) -> list[Row]:
    """Memory touched in this phase window, so an amendment made last epoch is judged again in this one."""
    touched = [(r, _touched_us(r[0], amendments)) for r in latest_memory(ctx.store, ctx.records)
               if r[0].memory_type is not MemoryType.NORMATIVE and r[0].effective_lifecycle not in GONE]
    recent = [(r, t) for r, t in touched if ctx.since_us is None or t > ctx.since_us]
    recent.sort(key=lambda pair: pair[1], reverse=True)
    return [r for r, _ in recent[:MAX_REVIEW]]


def _view(record: SupervisorMemoryRecord, amendments: Amendments, ctx: LoopContext) -> dict[str, Any]:
    shown = amendments.effective(record).record
    return {"memory_id": record.memory_id, "type": record.memory_type.value,
            "lifecycle": record.effective_lifecycle.value, "title": shown.title, "summary": shown.summary,
            "confidence": shown.confidence, "evidence": len(record.evidence),
            "age_days": max(0, (ctx.now_us - to_us(record.created_at)) // 86_400_000_000),
            "links": len(ctx.links.touching(NodeType.MEMORY, record.memory_id))}


class _Agent:
    def __init__(self, ctx: LoopContext) -> None:
        assert ctx.host is not None
        self.ctx = ctx
        self.host = ctx.host
        self.amendments = Amendments(ctx.store, ctx.clock)
        self.budget = Reflector(ctx.store, self.host.policy, self.host.mode, self.host.host_call,
                                ctx.clock).calls_today
        self.counts: dict[str, int] = {"reviewed": 0, "kept": 0, "amended": 0, "awaiting_approval": 0,
                                       "withdrawn": 0, "proposed": 0, "rejected_output": 0}

    def remaining(self) -> int:
        return self.host.policy.supervise_calls_per_day - self.budget()

    def call(self, profile: str, evidence: dict[str, Any], schema: dict[str, Any]) -> tuple[Any, str] | None:
        with self.ctx.store.engine.begin() as connection:  # counted before the call: failures spend budget too
            AuditLog(self.ctx.store, self.ctx.clock).append(
                connection, actor_id="supervisor", actor_type=ActorType.SUPERVISOR, action=MODEL_CALL_ACTION,
                target_type="supervisor_memory", target_id=self.ctx.run_id, correlation_id=self.ctx.run_id,
                reason=f"{profile}: budgeted call, recorded before it is made")
        try:
            result = self.host.host_call("host.model.generate",
                                         {"profile": profile, "evidence": evidence, "response_schema": schema})
        except HostCallError:
            return None
        return result.get("output"), str(result.get("model") or "unknown")[:64]

    def run(self) -> dict[str, int]:
        rows = _window(self.ctx, self.amendments)
        if not rows:
            return self.counts
        if self.remaining() < 1:
            return {"budget_exhausted": 1}
        by_id = {r[0].memory_id: r for r in rows}
        judged = self.call(JUDGE_PROFILE, {"memories": [_view(r[0], self.amendments, self.ctx) for r in rows]},
                           JUDGE_SCHEMA)
        if judged is None:
            return {"judge_failed": 1}
        verdicts = parse_verdicts(judged[0], known=set(by_id))
        self.counts["reviewed"] = len(verdicts)
        edits = 0
        for verdict in verdicts:
            row = by_id[verdict.memory_id]
            self._withdraw_if_worse(row[0], verdict)
            if verdict.action == "keep":
                self.counts["kept"] += 1
            elif verdict.action == "amend" and edits < MAX_EDITS and self.remaining() >= 1:
                edits += 1
                self._amend(row, verdict, judged[1])
            elif verdict.action in ("retire", "merge"):
                self.counts["proposed"] += self._propose(row, verdict, by_id)
        return self.counts

    def _withdraw_if_worse(self, record: SupervisorMemoryRecord, verdict: JudgeVerdict) -> None:
        applied = [a for a in self.amendments.for_memory(record.memory_id) if a.status is AmendmentStatus.APPLIED]
        if not applied or verdict.value >= applied[-1].value_before:
            return
        latest = applied[-1]
        if _approved(record, self.ctx):  # a person decides: draft the withdrawal instead of making it
            row = (record, len(self.ctx.records.history(SupervisorMemoryRecord, record.memory_id)))
            change = ChangeOp(op="add", path=f"/memory/{record.memory_id}/withdraw_amendment",
                              value=latest.amendment_id)
            self.counts["proposed"] += _draft(
                self.ctx, "memory_restructure", row, [change], f"Withdraw amendment: {record.title}",
                pid=amendment_proposal_id(record.memory_id, latest.amendment_id, withdraw=True))
            return
        self.amendments.save(latest.model_copy(update={"status": AmendmentStatus.WITHDRAWN}),
                             correlation_id=self.ctx.run_id)
        self.counts["withdrawn"] += 1

    def _amend(self, row: Row, verdict: JudgeVerdict, judge_model: str) -> None:
        record, revision = row
        evidence = {"memory": _view(record, self.amendments, self.ctx),
                    "judgement": {"value": verdict.value, "reason": verdict.reason}}
        edited = self.call(EDIT_PROFILE, evidence, EDIT_SCHEMA)
        edit = parse_edit(edited[0], record.memory_id) if edited else None
        if edit is None:
            self.counts["rejected_output"] += 1
            return
        approved = _approved(record, self.ctx)
        amendment = MemoryAmendment(
            amendment_id="amd-" + sha256_hex(f"{record.memory_id}|{revision}|{self.ctx.run_id}")[:32],
            workspace_id=self.ctx.store.workspace_id, memory_id=record.memory_id, base_revision=revision,
            title=edit.title, summary=edit.summary, reason=edit.reason, value_before=verdict.value,
            value_after=edit.expected_value,
            author=AmendmentAuthor(judge_model=judge_model, editor_model=edited[1], prompt_version=PROMPT_VERSION),
            status=AmendmentStatus.PROPOSED if approved else AmendmentStatus.APPLIED,
            created_at=from_us(self.ctx.clock()))
        self.amendments.save(amendment, correlation_id=self.ctx.run_id)
        self.ctx.links.add(MemoryLink(relation=LinkRelation.AMENDS, source_type=NodeType.AMENDMENT,
                                      source_id=amendment.amendment_id, target_type=NodeType.MEMORY,
                                      target_id=record.memory_id), loop_run_id=self.ctx.run_id)
        self.counts["awaiting_approval" if approved else "amended"] += 1
        if approved:
            change = ChangeOp(op="add", path=f"/memory/{record.memory_id}/amendment",
                              value=amendment.amendment_id)
            _draft(self.ctx, "memory_restructure", row, [change], f"Amend: {record.title}",
                   pid=amendment_proposal_id(record.memory_id, amendment.amendment_id))

    def _propose(self, row: Row, verdict: JudgeVerdict, by_id: dict[str, Row]) -> int:
        record = row[0]
        if verdict.action == "retire":
            return _draft(self.ctx, "memory_retirement", row, [_set(record.memory_id, MemoryLifecycle.RETIRED)],
                          f"Retire (low value): {record.title}")
        keep = by_id[verdict.merge_with][0].memory_id if verdict.merge_with in by_id else None
        if keep is None:
            return 0
        changes = [_set(record.memory_id, MemoryLifecycle.SUPERSEDED),
                   ChangeOp(op="add", path=f"/memory/{record.memory_id}/superseded_by", value=keep)]
        return _draft(self.ctx, "memory_restructure", row, changes, f"Merge into {keep}: {record.title}")


def run_mem_agent(ctx: LoopContext) -> dict[str, int]:
    host = ctx.host
    if host is None or not host.policy.allows(host.mode, *PERMISSIONS):
        return {"mem_agent_skipped": 1}
    return _Agent(ctx).run()
