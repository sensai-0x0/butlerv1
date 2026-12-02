"""Phase-loop insight rules. Pure, deterministic functions over a phase's memory; no I/O, no model.

Each rule returns observations. Only those that set `proposes` become candidates, and those
still need a named person to approve them.
"""

from __future__ import annotations

from collections import defaultdict
from collections.abc import Sequence
from datetime import datetime

from ..domain._common import slug
from ..domain.candidate import CandidateStatus, KnowledgeCandidate
from ..domain.decision import DecisionStatus, fold_decisions
from ..domain.evaluation import EvalReport
from ..domain.evidence import Evidence, EvidenceKind
from ..domain.experience import Experience, ExperienceKind
from ..domain.knowledge import KnowledgeItem, KnowledgeKind
from ..domain.phase_review import MAX_INSIGHT_DETAIL_CHARS, MAX_INSIGHT_TITLE_CHARS, Insight, InsightKind

RECURRING_MIN_SESSIONS = 3
CHURN_MIN_SESSIONS = 2
BACKLOG_STALE_DAYS = 14
EVAL_DROP_TOLERANCE = 0.05
MAX_EVIDENCE = 5


def _title(text: str) -> str:
    return text if len(text) <= MAX_INSIGHT_TITLE_CHARS else text[: MAX_INSIGHT_TITLE_CHARS - 1] + "…"


def _detail(text: str) -> str:
    return text if len(text) <= MAX_INSIGHT_DETAIL_CHARS else text[: MAX_INSIGHT_DETAIL_CHARS - 1] + "…"


def _cite(experiences: Sequence[Experience]) -> tuple[Evidence, ...]:
    return tuple(Evidence(EvidenceKind.EXPERIENCE, e.id, e.summary[:200]) for e in experiences[:MAX_EVIDENCE])


def _failure_label(e: Experience) -> str:
    if e.kind is ExperienceKind.TOOL_FAILURE:
        return e.attr("command") or e.attr("tool")
    if e.kind is ExperienceKind.TEST_RESULT and e.attr("status") == "failed":
        return e.attr("suite") or "tests"
    if e.kind is ExperienceKind.GUARD_DENIAL:
        return e.summary
    return ""


def recurring_failures(experiences: Sequence[Experience], min_sessions: int = RECURRING_MIN_SESSIONS) -> list[Insight]:
    """The same command, suite or guard failing in several sessions: a lesson nobody captured."""
    first_per_session: dict[str, dict[str, Experience]] = defaultdict(dict)
    totals: dict[str, int] = defaultdict(int)
    for e in experiences:
        label = _failure_label(e)
        if label:
            first_per_session[label].setdefault(e.session_id, e)
            totals[label] += 1
    insights = [
        Insight(
            kind=InsightKind.RECURRING_FAILURE,
            title=_title(f"Recurring failure: {label}"),
            detail=_detail(
                f"'{label}' failed in {len(sessions)} sessions this phase ({totals[label]} times). "
                "Capture the fix or the correct invocation so the next agent does not repeat it."
            ),
            sessions=len(sessions),
            evidence=_cite(list(sessions.values())),
            proposes=KnowledgeKind.PITFALL,
            key=f"pitfall/recurring-{slug(label, 40)}",
        )
        for label, sessions in first_per_session.items()
        if len(sessions) >= min_sessions
    ]
    return sorted(insights, key=lambda i: (-i.sessions, i.title))


def decision_churn(
    experiences: Sequence[Experience], min_sessions: int = CHURN_MIN_SESSIONS
) -> tuple[float, list[Insight]]:
    """Reversal rate across all decisions, plus decisions reversed again and again across sessions."""
    decisions = fold_decisions(experiences)
    if not decisions:
        return 0.0, []
    reversed_ = [d for d in decisions if d.status is DecisionStatus.REVERSED]
    by_theme: dict[str, list] = defaultdict(list)
    for d in reversed_:
        by_theme[slug(d.text, 40)].append(d)
    by_id = {e.id: e for e in experiences}
    insights: list[Insight] = []
    for theme, group in sorted(by_theme.items()):
        sessions = {d.session_id for d in group}
        if len(sessions) < min_sessions:
            continue
        reasons = "; ".join(dict.fromkeys(d.reversal_reason for d in group if d.reversal_reason))
        records = [by_id[i] for d in group for i in d.evidence_ids if i in by_id]
        insights.append(
            Insight(
                kind=InsightKind.DECISION_CHURN,
                title=_title(f"Decision keeps being reversed: {group[0].text}"),
                detail=_detail(
                    f"'{group[0].text}' was decided and reversed in {len(sessions)} sessions. "
                    f"Reasons given: {reasons or 'none recorded'}. Settle it once, as a rule or an ADR."
                ),
                sessions=len(sessions),
                evidence=_cite(records),
                proposes=KnowledgeKind.PITFALL,
                key=f"pitfall/decision-churn-{theme}",
            )
        )
    return len(reversed_) / len(decisions), insights


def review_backlog(
    candidates: Sequence[KnowledgeCandidate], now: datetime, stale_days: int = BACKLOG_STALE_DAYS
) -> tuple[dict[str, int], list[Insight]]:
    """How the human review queue is keeping up. Never proposes: only people can clear it."""
    pending = [c for c in candidates if c.is_pending]
    oldest = max(((now - c.created_at).days for c in pending), default=0)
    stats = {
        "pending": len(pending),
        "oldest_pending_days": oldest,
        "approved": sum(1 for c in candidates if c.status is CandidateStatus.APPROVED),
        "rejected": sum(1 for c in candidates if c.status is CandidateStatus.REJECTED),
    }
    if oldest < stale_days:
        return stats, []
    insight = Insight(
        kind=InsightKind.REVIEW_BACKLOG,
        title=_title(f"{len(pending)} candidate(s) waiting for review"),
        detail=_detail(
            f"The oldest pending candidate is {oldest} days old. Lessons agents cannot use yet are lost "
            "value; review them with `butler-intel candidates`."
        ),
    )
    return stats, [insight]


def dormant_knowledge(knowledge: Sequence[KnowledgeItem], experiences: Sequence[Experience]) -> list[Insight]:
    """Scoped knowledge whose paths nobody touched this phase. A retire suggestion, never a retirement."""
    paths = {e.attr("path") for e in experiences if e.attr("path")}
    insights: list[Insight] = []
    for item in knowledge:
        if not item.is_active or not item.scope or any(item.applies_to(p) for p in paths):
            continue
        insights.append(
            Insight(
                kind=InsightKind.DORMANT_KNOWLEDGE,
                title=_title(f"No activity this phase under the scope of {item.key}"),
                detail=_detail(
                    f"{item.key} v{item.version} applies to {', '.join(item.scope)}, which nobody changed this "
                    "phase. Check it is still true; retire it only after review."
                ),
                evidence=(Evidence(EvidenceKind.DOC, f"knowledge/{item.key}"),),
            )
        )
    return insights


def eval_trend(reports: Sequence[EvalReport], tolerance: float = EVAL_DROP_TOLERANCE) -> list[Insight]:
    """Retrieval metrics that fell by more than `tolerance` between the first and last run of the phase."""
    by_dataset: dict[str, list[EvalReport]] = defaultdict(list)
    for report in sorted(reports, key=lambda r: r.created_at):
        by_dataset[report.dataset].append(report)
    insights: list[Insight] = []
    for dataset, runs in sorted(by_dataset.items()):
        first, last = dict(runs[0].metrics), dict(runs[-1].metrics)
        drops = [
            f"{name} {first[name]:.2f} → {last[name]:.2f}"
            for name in sorted(set(first) & set(last))
            if first[name] - last[name] > tolerance
        ]
        if len(runs) > 1 and drops:
            insights.append(
                Insight(
                    kind=InsightKind.EVAL_TREND,
                    title=_title(f"Eval '{dataset}' declined this phase"),
                    detail=_detail(f"Across {len(runs)} runs: {'; '.join(drops)}. Find the change that caused it."),
                    evidence=tuple(Evidence(EvidenceKind.DOC, f"eval/{r.id}") for r in (runs[0], runs[-1])),
                )
            )
    return insights
