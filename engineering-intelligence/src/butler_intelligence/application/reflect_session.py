"""Use case: summarize a session and propose (never approve) candidate knowledge.

Heuristics are deliberately conservative and deterministic:
  * a test suite that failed and later passed in the same session -> regression candidate
  * the same guard denial hit 2+ times -> pitfall candidate
  * the same command failing 2+ times -> pitfall candidate
"""

from __future__ import annotations

from collections import Counter
from collections.abc import Sequence

from ..domain._common import slug
from ..domain.candidate import KnowledgeCandidate
from ..domain.decision import DecisionStatus, fold_decisions
from ..domain.evidence import Evidence, EvidenceKind
from ..domain.experience import Experience, ExperienceKind
from ..domain.knowledge import KnowledgeKind
from ..domain.reflection import Reflection
from ..governance import GovernanceError
from . import Workspace
from .memory_links import link_derived
from .propose_knowledge import propose

REFLECTOR_IDENTITY = "agent:session-reflection"
REPEAT_THRESHOLD = 2
REFLECTION_CONFIDENCE = 0.4
MAX_EVIDENCE = 5
MAX_HIGHLIGHTS = 10
_slug = slug  # shared with the phase loop so both generate keys the same way


def _evidence(experiences: Sequence[Experience]) -> tuple[Evidence, ...]:
    return tuple(Evidence(EvidenceKind.EXPERIENCE, e.id, e.summary[:200]) for e in experiences[:MAX_EVIDENCE])


def _recovered_suites(exps: Sequence[Experience]) -> dict[str, list[Experience]]:
    timeline: dict[str, list[Experience]] = {}
    for e in exps:
        if e.kind is ExperienceKind.TEST_RESULT:
            timeline.setdefault(e.attr("suite") or "tests", []).append(e)
    recovered: dict[str, list[Experience]] = {}
    for suite, runs in timeline.items():
        statuses = [r.attr("status") for r in runs]
        if "failed" in statuses and statuses[-1] == "passed":
            recovered[suite] = runs
    return recovered


def _repeated(exps: Sequence[Experience], kind: ExperienceKind, attr: str) -> dict[str, list[Experience]]:
    groups: dict[str, list[Experience]] = {}
    for e in exps:
        if e.kind is kind:
            label = e.summary if attr == "summary" else e.attr(attr)
            if label:
                groups.setdefault(label, []).append(e)
    return {k: v for k, v in groups.items() if len(v) >= REPEAT_THRESHOLD}


def _draft_candidates(session_id: str, exps: Sequence[Experience]) -> list[KnowledgeCandidate]:
    drafts: list[KnowledgeCandidate] = []

    def draft(key: str, kind: KnowledgeKind, title: str, body: str, ev: Sequence[Experience]) -> None:
        drafts.append(
            KnowledgeCandidate(
                key=key,
                kind=kind,
                title=title[:120],
                body=body,
                proposed_by=REFLECTOR_IDENTITY,
                source_session=session_id,
                evidence=_evidence(ev),
                confidence=REFLECTION_CONFIDENCE,
            )
        )

    for suite, runs in _recovered_suites(exps).items():
        failing = next((r.attr("failing") for r in runs if r.attr("failing")), "")
        draft(
            f"regression/{_slug(suite)}",
            KnowledgeKind.REGRESSION,
            f"Regression recovered in {suite}",
            f"Suite '{suite}' failed and was fixed in one session. Failing tests: {failing or 'unrecorded'}. "
            "Review whether a guard test or rule should prevent recurrence.",
            runs,
        )
    for reason, hits in _repeated(exps, ExperienceKind.GUARD_DENIAL, "summary").items():
        draft(
            f"pitfall/guard-{_slug(reason, 40)}",
            KnowledgeKind.PITFALL,
            "Repeated guardrail denial",
            f"A guardrail blocked the same change {len(hits)} times: {reason}",
            hits,
        )
    by_id = {e.id: e for e in exps}
    for decision in fold_decisions(exps):
        records = [by_id[i] for i in decision.evidence_ids if i in by_id]
        if decision.status is DecisionStatus.REVERSED:
            draft(
                f"pitfall/reversed-{_slug(decision.text, 40)}",
                KnowledgeKind.PITFALL,
                f"Reversed decision: {decision.text}",
                f"'{decision.text}' was decided and then reversed in one session: {decision.reversal_reason}. "
                "Check this before deciding the same way again.",
                records,
            )
        elif decision.durable:
            alternatives = "; ".join(decision.alternatives) or "none recorded"
            draft(
                f"decision/{_slug(decision.text, 60)}",
                KnowledgeKind.DECISION,
                decision.text,
                f"{decision.text}. Reason: {decision.reason or 'not recorded'}. "
                f"Alternatives considered: {alternatives}. Held to the end of the session.",
                records,
            )
    for command, hits in _repeated(exps, ExperienceKind.TOOL_FAILURE, "command").items():
        draft(
            f"pitfall/command-{_slug(command, 40)}",
            KnowledgeKind.PITFALL,
            "Command failed repeatedly",
            f"`{command}` failed {len(hits)} times in one session. Capture the correct invocation.",
            hits,
        )
    return drafts


def _highlights(exps: Sequence[Experience], failures: int) -> tuple[str, ...]:
    notes = [f"{len(exps)} events, {failures} failures"]
    decisions = fold_decisions(exps)
    if decisions:
        acked = sum(1 for d in decisions if d.status is DecisionStatus.ACKNOWLEDGED)
        reversed_count = sum(1 for d in decisions if d.status is DecisionStatus.REVERSED)
        notes.append(f"decisions: {len(decisions)} made, {acked} acknowledged, {reversed_count} reversed")
    notes.extend(f"failure: {e.summary}" for e in exps if e.is_failure)
    return tuple(notes[:MAX_HIGHLIGHTS])


def reflect(ws: Workspace, session_id: str, propose_candidates: bool = True) -> Reflection:
    exps = ws.experiences.for_session(session_id)
    failures = sum(1 for e in exps if e.is_failure)
    tools = Counter(e.attr("tool") for e in exps if e.attr("tool"))
    files = sorted({e.attr("path") for e in exps if e.attr("path")})
    candidate_ids: list[str] = []
    if propose_candidates:
        for draft in _draft_candidates(session_id, exps):
            try:
                candidate_ids.append(propose(ws, draft).id)
            except GovernanceError:
                continue  # e.g. key already active: a human already captured this lesson
    reflection = Reflection(
        session_id=session_id,
        experience_count=len(exps),
        failure_count=failures,
        tools_used=tuple(sorted(tools.items())),
        files_touched=tuple(files[:50]),
        highlights=_highlights(exps, failures),
        candidate_ids=tuple(candidate_ids),
        created_at=ws.clock(),
    )
    with ws.store.transaction():
        saved = ws.reflections.add(reflection)
        link_derived(ws, saved.candidate_ids, saved.id)
    return saved
