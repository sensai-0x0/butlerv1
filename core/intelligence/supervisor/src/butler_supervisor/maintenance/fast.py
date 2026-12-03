"""Fast loop (every prune): findings become hypothesis memory, and finding status moves that memory's lifecycle.

One hypothesis row per finding (id derived from the finding id, so reruns are idempotent). Each move is a new
revision; moves that need a person (promoted, rejected, retired, or anything touching promoted memory) are never
made here: they are counted as blocked and left to an approved memory.lifecycle proposal.
"""

from __future__ import annotations

from butler_supervisor.domain.lifecycle import MemoryLifecycle, can_move, lifecycle_for_finding, needs_approval
from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType
from butler_supervisor.domain.loops import DAY_US
from butler_supervisor.domain.memory import MemoryType, SourceRecord, SupervisorMemoryRecord
from butler_supervisor.domain.primitives import EpistemicStatus, sha256_hex
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.maintenance.maintain import LoopContext
from butler_supervisor.maintenance.queries import ids
from butler_supervisor.storage.clock import from_us

HYPOTHESIS_TTL_US = 30 * DAY_US
MAX_EVIDENCE = 20
NEVER_CREATE = frozenset({MemoryLifecycle.SUPERSEDED})


def hypothesis_id(finding_id: str) -> str:
    return "hyp-" + sha256_hex(finding_id)[:32]


def _hypothesis(ctx: LoopContext, finding: Finding, lifecycle: MemoryLifecycle) -> SupervisorMemoryRecord:
    now = ctx.clock()
    return SupervisorMemoryRecord(
        memory_id=hypothesis_id(finding.finding_id), workspace_id=ctx.store.workspace_id,
        memory_type=MemoryType.HYPOTHESIS, epistemic_status=EpistemicStatus.HYPOTHESIS,
        title=finding.title, summary=finding.description[:2000], confidence=finding.confidence,
        confidence_rationale=finding.confidence_rationale, evidence=finding.evidence[:MAX_EVIDENCE],
        source_record=SourceRecord(record_type="finding", record_id=finding.finding_id),
        inspected_versions=finding.inspected_versions, created_at=from_us(now),
        expires_at=from_us(now + HYPOTHESIS_TTL_US), lifecycle=lifecycle)


def _link(ctx: LoopContext, relation: LinkRelation, source: tuple[NodeType, str], target: tuple[NodeType, str]) -> None:
    ctx.links.add(MemoryLink(relation=relation, source_type=source[0], source_id=source[1], target_type=target[0],
                             target_id=target[1]), loop_run_id=ctx.run_id)


def _create(ctx: LoopContext, finding: Finding, lifecycle: MemoryLifecycle) -> None:
    record = _hypothesis(ctx, finding, lifecycle)
    ctx.records.save(record, correlation_id=ctx.run_id)
    memory = (NodeType.MEMORY, record.memory_id)
    _link(ctx, LinkRelation.DERIVED_FROM, memory, (NodeType.FINDING, finding.finding_id))
    for evidence in record.evidence:
        _link(ctx, LinkRelation.EVIDENCE_FOR, (NodeType.EVIDENCE, evidence.evidence_id), memory)


def _move(ctx: LoopContext, current: SupervisorMemoryRecord, finding: Finding, target: MemoryLifecycle) -> None:
    now = ctx.clock()
    revision = current.model_copy(update={
        "lifecycle": target, "confidence": finding.confidence, "created_at": from_us(now),
        "expires_at": from_us(now + HYPOTHESIS_TTL_US), "evidence": finding.evidence[:MAX_EVIDENCE]})
    ctx.records.save(SupervisorMemoryRecord.model_validate(revision.model_dump()), correlation_id=ctx.run_id)
    if target is MemoryLifecycle.REFUTED:
        _link(ctx, LinkRelation.EVIDENCE_AGAINST, (NodeType.FINDING, finding.finding_id),
              (NodeType.MEMORY, current.memory_id))


def run_fast(ctx: LoopContext) -> dict[str, int]:
    counts = {"created": 0, "moved": 0, "blocked": 0, "unchanged": 0}
    for finding_id in ids(ctx.store, "findings", "finding_id"):
        finding = ctx.records.latest(Finding, finding_id)
        if finding is None:
            continue
        target = lifecycle_for_finding(finding.status)
        current = ctx.records.latest(SupervisorMemoryRecord, hypothesis_id(finding_id))
        if current is None:
            if target is None or target in NEVER_CREATE:
                counts["unchanged"] += 1
            else:
                _create(ctx, finding, target)
                counts["created"] += 1
            continue
        state = current.effective_lifecycle
        if target is None or target is state:
            counts["unchanged"] += 1
        elif needs_approval(state, target) or not can_move(MemoryType.HYPOTHESIS, state, target):
            counts["blocked"] += 1
        else:
            _move(ctx, current, finding, target)
            counts["moved"] += 1
    return counts
