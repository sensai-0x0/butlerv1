"""Phase loop (every 7 days or at a milestone): consolidate the Supervisor's memory and draft proposals.

1. Expire rows past `expires_at` (a new revision; promoted rows are never touched).
2. Link duplicates (same type and title) and contradictions (same title, one upheld and one refuted).
3. Draft memory.lifecycle proposals for a person: promote supported hypotheses, retire hypotheses whose finding
   was resolved, and supersede duplicates. Drafts start at `proposed` and move to `awaiting_approval` through
   `application.proposals.transition` (no experiment for memory.lifecycle). Proposals change nothing; Swift
   applies them after Touch ID.
"""

from __future__ import annotations

from collections import defaultdict

from butler_supervisor.application.proposals import transition
from butler_supervisor.domain.lifecycle import MemoryLifecycle, can_move, needs_approval
from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType
from butler_supervisor.domain.memory import MemoryType, SupervisorMemoryRecord
from butler_supervisor.domain.primitives import sha256_hex
from butler_supervisor.domain.proposals import ChangeOp, ImprovementProposal, PriorityScore, diff_hash
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.maintenance.maintain import LoopContext
from butler_supervisor.maintenance.queries import latest_memory
from butler_supervisor.storage.clock import from_us, to_us

L = MemoryLifecycle
Row = tuple[SupervisorMemoryRecord, int]
UPHELD = frozenset({L.SUPPORTED, L.PROMOTED, L.ACTIVE})
GONE = frozenset({L.EXPIRED, L.RETIRED, L.SUPERSEDED, L.REJECTED})
_PATH_SAFE = frozenset("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.-")
PRIORITY = PriorityScore(impact=0.4, confidence=0.6, risk=0.1, effort=0.1, reversibility=1.0, alignment=0.8)


def proposal_id(proposal_type: str, memory_id: str, revision: int) -> str:
    return "prop-mem-" + sha256_hex(f"{proposal_type}|{memory_id}|{revision}")[:32]


def amendment_proposal_id(memory_id: str, amendment_id: str, *, withdraw: bool = False) -> str:
    kind = "amendment_withdraw" if withdraw else "amendment"
    return "prop-mem-" + sha256_hex(f"{kind}|{memory_id}|{amendment_id}")[:32]


def _key(record: SupervisorMemoryRecord) -> tuple[str, str]:
    return record.memory_type.value, " ".join(record.title.lower().split())


def _order(row: Row) -> tuple[int, str, str]:
    record = row[0]
    return to_us(record.created_at), record.source_record.record_id, record.memory_id


def _expire(ctx: LoopContext, rows: list[Row]) -> list[Row]:
    kept: list[Row] = []
    for record, revision in rows:
        state = record.effective_lifecycle
        overdue = record.expires_at is not None and to_us(record.expires_at) <= ctx.now_us
        if overdue and can_move(record.memory_type, state, L.EXPIRED) and not needs_approval(state, L.EXPIRED):
            expired = record.model_copy(update={"lifecycle": L.EXPIRED, "created_at": from_us(ctx.clock())})
            ctx.records.save(SupervisorMemoryRecord.model_validate(expired.model_dump()), correlation_id=ctx.run_id)
            kept.append((expired, revision + 1))
        else:
            kept.append((record, revision))
    return kept


def _link(ctx: LoopContext, relation: LinkRelation, source: str, target: str) -> bool:
    return ctx.links.add(MemoryLink(relation=relation, source_type=NodeType.MEMORY, source_id=source,
                                    target_type=NodeType.MEMORY, target_id=target), loop_run_id=ctx.run_id)


def _relate(ctx: LoopContext, rows: list[Row]) -> tuple[dict[str, str], int]:
    """Returns {duplicate memory id: the id it duplicates} and the number of contradiction links."""
    groups: dict[tuple[str, str], list[Row]] = defaultdict(list)
    for row in rows:
        if row[0].effective_lifecycle not in GONE:
            groups[_key(row[0])].append(row)
    duplicates: dict[str, str] = {}
    contradictions = 0
    for members in groups.values():
        members.sort(key=_order)
        upheld = [r for r, _ in members if r.effective_lifecycle in UPHELD]
        refuted = [r for r, _ in members if r.effective_lifecycle is L.REFUTED]
        for later in upheld[1:]:
            duplicates[later.memory_id] = upheld[0].memory_id
            _link(ctx, LinkRelation.DUPLICATES, later.memory_id, upheld[0].memory_id)
        for against in refuted:
            contradictions += sum(_link(ctx, LinkRelation.CONTRADICTS, against.memory_id, r.memory_id) for r in upheld)
    return duplicates, contradictions


def _proposal(ctx: LoopContext, kind: str, row: Row, changes: list[ChangeOp], title: str,
              pid: str | None = None) -> ImprovementProposal:
    record, revision = row
    now = from_us(ctx.clock())
    operations = tuple(changes)
    return ImprovementProposal(
        proposal_id=pid or proposal_id(kind, record.memory_id, revision), workspace_id=ctx.store.workspace_id,
        proposal_type=kind, approval_class="memory.lifecycle", title=title[:200],
        problem_statement=record.summary[:4000], supporting_findings=(record.source_record.record_id,),
        supporting_evidence=record.evidence, affected_components=("supervisor_memory",),
        baseline_versions={"memory": f"{record.memory_id}.r{revision}"[:128]}, proposed_changes=operations,
        proposed_diff_hash=diff_hash(operations), expected_benefits=("Agents rely only on memory a person approved",),
        expected_risks=(), confidence=record.confidence, priority=PRIORITY, impact="low",
        implementation_complexity="low", evaluation_plan_id="plan-memory-lifecycle",
        rollback_plan="Restore the previous memory revision; history is append-only.", status="proposed",
        proposer_id="supervisor", created_at=now, updated_at=now, version=1)


def _draft(ctx: LoopContext, kind: str, row: Row, changes: list[ChangeOp], title: str,
           pid: str | None = None) -> int:
    record, revision = row
    pid = pid or proposal_id(kind, record.memory_id, revision)
    if not set(record.memory_id) <= _PATH_SAFE or ctx.records.latest(ImprovementProposal, pid) is not None:
        return 0
    if record.source_record.record_type != "finding" or not record.evidence:
        return 0  # memory.lifecycle proposals must cite the finding behind the memory
    proposal = _proposal(ctx, kind, row, changes, title, pid)
    ctx.records.save(proposal, correlation_id=ctx.run_id)
    # memory.lifecycle needs no experiment (AUTHORITY.md), so the shared state machine lets it go straight on.
    ready = transition(proposal, "awaiting_approval", from_us(ctx.clock()), actor="supervisor")
    ctx.records.save(ready, correlation_id=ctx.run_id)
    ctx.links.add(MemoryLink(relation=LinkRelation.PROPOSES, source_type=NodeType.PROPOSAL, source_id=pid,
                             target_type=NodeType.MEMORY, target_id=record.memory_id), loop_run_id=ctx.run_id)
    return 1


def _set(memory_id: str, state: L) -> ChangeOp:
    return ChangeOp(op="replace", path=f"/memory/{memory_id}/lifecycle", value=state.value)


def _proposals(ctx: LoopContext, rows: list[Row], duplicates: dict[str, str]) -> int:
    proposed = 0
    for row in rows:
        record = row[0]
        state = record.effective_lifecycle
        if record.memory_type is not MemoryType.HYPOTHESIS or state in GONE | {L.PROMOTED}:
            continue
        if record.memory_id in duplicates:
            keep = duplicates[record.memory_id]
            changes = [_set(record.memory_id, L.SUPERSEDED),
                       ChangeOp(op="add", path=f"/memory/{record.memory_id}/superseded_by", value=keep)]
            proposed += _draft(ctx, "memory_restructure", row, changes, f"Merge duplicate: {record.title}")
            continue
        finding = ctx.records.latest(Finding, record.source_record.record_id)
        if finding is not None and finding.status == "resolved":
            proposed += _draft(ctx, "memory_retirement", row, [_set(record.memory_id, L.RETIRED)],
                               f"Retire: {record.title}")
        elif state is L.SUPPORTED:
            changes = [_set(record.memory_id, L.PROMOTED),
                       ChangeOp(op="add", path=f"/memory/{record.memory_id}/promote_as", value="semantic")]
            proposed += _draft(ctx, "memory_promotion", row, changes, f"Promote: {record.title}")
    return proposed


CLOSED = frozenset({"rejected", "withdrawn", "superseded"})


def _settle_amendments(ctx: LoopContext) -> int:
    """A proposed amendment whose proposal a person closed is rejected (a new revision; nothing is edited)."""
    from butler_supervisor.domain.amendments import AmendmentStatus
    from butler_supervisor.storage.amendments import Amendments

    amendments, settled = Amendments(ctx.store, ctx.clock), 0
    for amendment in amendments.with_status(AmendmentStatus.PROPOSED):
        proposal = ctx.records.latest(ImprovementProposal,
                                      amendment_proposal_id(amendment.memory_id, amendment.amendment_id))
        if proposal is not None and proposal.status in CLOSED:
            amendments.save(amendment.model_copy(update={"status": AmendmentStatus.REJECTED}),
                            correlation_id=ctx.run_id)
            settled += 1
    return settled


def run_phase(ctx: LoopContext) -> dict[str, int]:
    before = latest_memory(ctx.store, ctx.records)
    rows = _expire(ctx, before)
    expired = sum(1 for (a, _), (b, _) in zip(before, rows, strict=True) if a is not b)
    duplicates, contradictions = _relate(ctx, rows)
    live = [r for r in rows if r[0].effective_lifecycle not in GONE]  # refuted rows may still be retired
    counts = {"expired": expired, "duplicates": len(duplicates), "contradictions": contradictions,
              "proposed": _proposals(ctx, live, duplicates), "amendments_rejected": _settle_amendments(ctx)}
    if ctx.host is None:
        return counts
    from butler_supervisor.maintenance.mem_agent import run_mem_agent  # model work only with a host

    review = run_mem_agent(ctx)
    return counts | {k: v + counts.get(k, 0) if k == "proposed" else v for k, v in review.items()}
