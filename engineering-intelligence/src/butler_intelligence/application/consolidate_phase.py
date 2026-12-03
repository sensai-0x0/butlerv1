"""Use case: the phase loop. Consolidate common insights across sessions at a phase juncture.

Run when a milestone completes (`butler-intel consolidate --phase M3`). The window runs from the
end of the previous review (or `DEFAULT_WINDOW_DAYS` back) to now. Insight rules are deterministic
(`governance/insights.py`). Insights worth keeping are filed as candidates; nothing is approved here.
"""

from __future__ import annotations

from datetime import datetime, timedelta

from ..domain._common import new_id
from ..domain.candidate import KnowledgeCandidate
from ..domain.decision import fold_decisions
from ..domain.evidence import Evidence, EvidenceKind
from ..domain.phase_review import PHASE_RE, Insight, PhaseReview
from ..governance import GovernanceError
from ..governance.insights import (
    decision_churn,
    dormant_knowledge,
    eval_trend,
    recurring_failures,
    review_backlog,
)
from . import Workspace
from .memory_links import link_derived
from .propose_knowledge import propose

DEFAULT_WINDOW_DAYS = 30
PHASE_REVIEWER_IDENTITY = "agent:phase-review"
PHASE_CONFIDENCE = 0.5
MAX_CANDIDATE_EVIDENCE = 4


class PhaseError(ValueError):
    """The phase review could not run as asked."""


def _window_start(ws: Workspace, since: datetime | None, end: datetime) -> datetime:
    if since is not None:
        if since > end:
            raise PhaseError("since must be before the end of the window (now)")
        return since
    latest = ws.store.phase_reviews.latest()
    return latest.window_end if latest else end - timedelta(days=DEFAULT_WINDOW_DAYS)


def _candidate(insight: Insight, phase: str, review_id: str) -> KnowledgeCandidate:
    if insight.proposes is None or insight.key is None:
        raise PhaseError("only insights that propose a kind and key become candidates")
    return KnowledgeCandidate(
        key=insight.key,
        kind=insight.proposes,
        title=insight.title,
        body=insight.detail,
        proposed_by=PHASE_REVIEWER_IDENTITY,
        source_session=f"phase:{phase}",
        evidence=(
            Evidence(EvidenceKind.DOC, f"phase-review/{review_id}"),
            *insight.evidence[:MAX_CANDIDATE_EVIDENCE],
        ),
        confidence=PHASE_CONFIDENCE,
    )


def consolidate(ws: Workspace, phase: str, created_by: str, since: datetime | None = None) -> PhaseReview:
    if not PHASE_RE.match(phase):
        raise PhaseError("phase must be 1-40 chars of letters, digits, '.', '_' or '-' (for example M3)")
    if not created_by.strip():
        raise PhaseError("created_by is required")
    end = ws.clock()
    start = _window_start(ws, since, end)
    experiences = ws.experiences.between(start, end)
    candidates = [c for c in ws.candidates.list(None) if c.is_pending or start <= c.created_at <= end]
    reports = ws.evaluations.between(start, end)

    reversal_rate, churn = decision_churn(experiences)
    backlog_stats, backlog = review_backlog(candidates, now=end)
    insights = [
        *recurring_failures(experiences),
        *churn,
        *backlog,
        *dormant_knowledge(ws.knowledge.active(), experiences),
        *eval_trend(reports),
    ]
    metrics = {
        "sessions": len({e.session_id for e in experiences}),
        "experiences": len(experiences),
        "failures": sum(1 for e in experiences if e.is_failure),
        "decisions": len(fold_decisions(experiences)),
        "decision_reversal_rate": round(reversal_rate, 4),
        "eval_reports": len(reports),
        "insights": len(insights),
        **backlog_stats,
    }
    review_id = new_id("phase")
    with ws.store.transaction():
        candidate_ids: list[str] = []
        for insight in insights:
            if insight.proposes is None:
                continue
            try:
                candidate_ids.append(propose(ws, _candidate(insight, phase, review_id)).id)
            except GovernanceError:
                continue  # e.g. the key is already active knowledge: a person captured it already
        review = PhaseReview(
            id=review_id,
            phase=phase,
            window_start=start,
            window_end=end,
            metrics=tuple(sorted((k, float(v)) for k, v in metrics.items())),
            insights=tuple(insights),
            candidate_ids=tuple(candidate_ids),
            created_by=created_by.strip(),
            created_at=end,
        )
        ws.store.phase_reviews.add(review)
        link_derived(ws, review.candidate_ids, review.id)
    return review
