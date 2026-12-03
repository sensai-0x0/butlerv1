"""Phase loop: deterministic cross-session insights, consolidated when a milestone completes."""

from __future__ import annotations

from datetime import timedelta

import psycopg
import pytest

from butler_intelligence.application import Workspace
from butler_intelligence.application.approve_knowledge import approve
from butler_intelligence.application.consolidate_phase import PhaseError, consolidate
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.domain.decision import Decision, DecisionStatus, status_update
from butler_intelligence.domain.evaluation import EvalReport
from butler_intelligence.domain.experience import Experience, ExperienceKind
from butler_intelligence.domain.knowledge import KnowledgeKind
from butler_intelligence.domain.memory import LOOPS, MemoryLoop, MemoryTier
from butler_intelligence.domain.phase_review import Insight, InsightKind, PhaseReview
from butler_intelligence.governance.insights import (
    decision_churn,
    dormant_knowledge,
    eval_trend,
    recurring_failures,
    review_backlog,
)
from conftest import T0, make_candidate


def _fail(session: str, command: str = "bun run test", day: int = 0) -> Experience:
    return Experience(
        session_id=session,
        kind=ExperienceKind.TOOL_FAILURE,
        summary=f"Bash {command} failed",
        source="hook",
        attributes=(("command", command), ("tool", "Bash")),
        occurred_at=T0 + timedelta(days=day),
    )


def _edit(session: str, path: str, day: int = 0) -> Experience:
    return Experience(
        session_id=session,
        kind=ExperienceKind.TOOL_USE,
        summary=f"Edit {path}",
        source="hook",
        attributes=(("path", path), ("tool", "Edit")),
        occurred_at=T0 + timedelta(days=day),
    )


def _reversed(session: str, text: str, day: int = 0) -> list[Experience]:
    at = T0 + timedelta(days=day)
    made = Decision(session_id=session, text=text, reason="", decided_at=at)
    return [made.to_experience(), status_update(made, DecisionStatus.REVERSED, "did not hold up", at)]


def test_domain_invariants_for_decisions_insights_and_reviews() -> None:
    with pytest.raises(ValueError, match="reason"):
        Decision(session_id="s", text="ok", reason="r" * 201)
    with pytest.raises(ValueError, match="alternatives"):
        Decision(session_id="s", text="ok", alternatives=("a", "b", "c", "d"))
    with pytest.raises(ValueError, match=r"\|"):
        Decision(session_id="s", text="ok", alternatives=("a|b",))
    with pytest.raises(ValueError, match="active only"):
        status_update(Decision(session_id="s", text="ok"), DecisionStatus.ACTIVE, "", T0)
    with pytest.raises(ValueError, match="title"):
        Insight(kind=InsightKind.EVAL_TREND, title=" ", detail="d")
    with pytest.raises(ValueError, match="detail"):
        Insight(kind=InsightKind.EVAL_TREND, title="t", detail="d" * 601)
    with pytest.raises(ValueError, match="both"):
        Insight(kind=InsightKind.EVAL_TREND, title="t", detail="d", proposes=KnowledgeKind.PITFALL)
    review = {"window_start": T0, "window_end": T0, "metrics": (), "insights": (), "created_by": "alex"}
    with pytest.raises(ValueError, match="phase"):
        PhaseReview(phase="bad phase", **review)
    with pytest.raises(ValueError, match="window"):
        PhaseReview(phase="M3", **{**review, "window_start": T0 + timedelta(days=1)})
    with pytest.raises(ValueError, match="created_by"):
        PhaseReview(phase="M3", **{**review, "created_by": " "})


def test_fold_drops_malformed_and_unknown_status_records() -> None:
    made = Decision(session_id="s", text="Use BM25", decided_at=T0)
    broken = Experience(
        session_id="s",
        kind=ExperienceKind.DECISION,
        summary="x",
        source="decision",
        attributes=(("decision", "y" * 200), ("decision_id", "dec_bad")),
        occurred_at=T0,
    )
    odd = Experience(
        session_id="s",
        kind=ExperienceKind.DECISION,
        summary="x",
        source="decision",
        attributes=(("decision_id", made.id), ("status", "maybe")),
        occurred_at=T0,
    )
    from butler_intelligence.domain.decision import fold_decisions

    [only] = fold_decisions([made.to_experience(), broken, odd])
    assert only.id == made.id and only.status is DecisionStatus.ACTIVE


def test_loops_are_defined_with_their_tiers() -> None:
    assert set(LOOPS) == {MemoryLoop.FAST, MemoryLoop.SESSION, MemoryLoop.PHASE}
    assert LOOPS[MemoryLoop.FAST].writes == (MemoryTier.WORKING,)
    assert MemoryTier.PHASE in LOOPS[MemoryLoop.PHASE].writes
    assert LOOPS[MemoryLoop.PHASE].trigger.startswith("milestone")


def test_recurring_failures_need_three_sessions() -> None:
    two = [_fail("a"), _fail("b"), _fail("b")]
    assert recurring_failures(two) == []
    three = [*two, _fail("c"), _fail("c", "bun run lint")]
    [insight] = recurring_failures(three)
    assert insight.kind is InsightKind.RECURRING_FAILURE and insight.sessions == 3
    assert insight.proposes is KnowledgeKind.PITFALL and insight.key == "pitfall/recurring-bun-run-test"
    assert len(insight.evidence) == 3  # one pointer per session, not per failure


def test_decision_churn_and_rate() -> None:
    exps = [*_reversed("a", "Store snapshots as YAML"), *_reversed("b", "Store snapshots as YAML")]
    kept = Decision(session_id="c", text="Use BM25", reason="", decided_at=T0)
    rate, insights = decision_churn([*exps, kept.to_experience()])
    assert rate == pytest.approx(2 / 3)
    assert [i.key for i in insights] == ["pitfall/decision-churn-store-snapshots-as-yaml"]
    assert decision_churn([kept.to_experience()]) == (0.0, [])


def test_review_backlog_flags_stale_candidates() -> None:
    fresh = make_candidate(created_at=T0)
    stale = make_candidate(key="rule/old-one", created_at=T0 - timedelta(days=20))
    stats, insights = review_backlog([fresh, stale], now=T0)
    assert stats == {"pending": 2, "oldest_pending_days": 20, "approved": 0, "rejected": 0}
    assert insights[0].kind is InsightKind.REVIEW_BACKLOG and insights[0].proposes is None
    assert review_backlog([fresh], now=T0)[1] == []


def test_dormant_knowledge_and_eval_trend(ws: Workspace) -> None:
    approve(ws, propose(ws, make_candidate()).id, "alex", "chrome rule")
    [item] = ws.knowledge.active()
    assert dormant_knowledge([item], [_edit("a", "core/macos/App.swift")])[0].kind is InsightKind.DORMANT_KNOWLEDGE
    assert dormant_knowledge([item], [_edit("a", "core/chrome/src/popup.tsx")]) == []
    old = EvalReport(dataset="retrieval", k=5, results=(), metrics=(("mrr", 0.9),), passed=True, created_at=T0)
    new = EvalReport(
        dataset="retrieval", k=5, results=(), metrics=(("mrr", 0.7),), passed=False, created_at=T0 + timedelta(days=3)
    )
    [trend] = eval_trend([old, new])
    assert trend.kind is InsightKind.EVAL_TREND and "mrr" in trend.detail
    assert eval_trend([old]) == []


def test_consolidate_writes_a_review_and_proposes_candidates(ws: Workspace, clock) -> None:
    for day, session in enumerate(("s1", "s2", "s3")):
        ws.experiences.add(_fail(session, day=day))
    for exp in _reversed("s1", "Use YAML snapshots") + _reversed("s2", "Use YAML snapshots", day=1):
        ws.experiences.add(exp)
    clock.advance(days=5)
    review = consolidate(ws, "M3", created_by="agent:phase-review")
    kinds = {i.kind for i in review.insights}
    assert {InsightKind.RECURRING_FAILURE, InsightKind.DECISION_CHURN} <= kinds
    assert dict(review.metrics)["sessions"] == 3.0
    keys = {ws.candidates.get(cid).key for cid in review.candidate_ids}
    assert keys == {"pitfall/recurring-bun-run-test", "pitfall/decision-churn-use-yaml-snapshots"}
    evidence = ws.candidates.get(review.candidate_ids[0]).evidence
    assert evidence[0].to_token() == f"doc:phase-review/{review.id}"
    assert ws.knowledge.active() == []  # the phase loop proposes; only people promote
    assert ws.store.phase_reviews.latest("M3").id == review.id
    clock.advance(days=1)
    second = consolidate(ws, "M4", created_by="alex")
    assert second.window_start == review.window_end and second.candidate_ids == ()
    assert [r.phase for r in ws.store.phase_reviews.list()] == ["M3", "M4"]
    assert ws.store.tier_counts()[MemoryTier.PHASE] == {"reviews": 2}


def test_consolidate_validates_input(ws: Workspace) -> None:
    with pytest.raises(PhaseError, match="phase"):
        consolidate(ws, "../M3", created_by="alex")
    with pytest.raises(PhaseError, match="created_by"):
        consolidate(ws, "M3", created_by=" ")
    with pytest.raises(PhaseError, match="before"):
        consolidate(ws, "M3", created_by="alex", since=T0 + timedelta(days=1))


@pytest.mark.postgres
def test_phase_reviews_are_append_only_in_postgres(pg_url: str, tmp_path, clock) -> None:
    from butler_intelligence.application import open_workspace
    from butler_intelligence.config import load_config

    config = load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path), "BUTLER_INTEL_DATABASE_URL": pg_url})
    with open_workspace(config, clock=clock) as ws:
        review = consolidate(ws, "M3", created_by="alex")
        conn = ws.store.conn
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("UPDATE butler_intel.phase_reviews SET phase = 'M9'")
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("DELETE FROM butler_intel.phase_reviews")
        tiers = {r["tier"] for r in conn.execute("SELECT tier FROM butler_intel.memory_hierarchy").fetchall()}
        assert "phase" in tiers
        audit = conn.execute(
            "SELECT detail FROM butler_intel.audit_events WHERE entity = 'phase_reviews' AND entity_id = %s",
            (review.id,),
        ).fetchone()
        assert audit["detail"] == {"phase": "M3"}
        names = [r["name"] for r in conn.execute("SELECT name FROM butler_intel.schema_migrations ORDER BY name")]
        assert "0003_memory_loops.sql" in names  # later migrations build on it
