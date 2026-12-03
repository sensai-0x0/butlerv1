"""Phase 3: the application records typed links as memory moves between types (both store adapters)."""

from __future__ import annotations

import pytest

from butler_intelligence.application import Workspace
from butler_intelligence.application.approve_knowledge import approve
from butler_intelligence.application.consolidate_phase import consolidate
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.application.reflect_session import reflect
from butler_intelligence.application.supersede_knowledge import propose_supersession
from butler_intelligence.domain.evidence import Evidence, EvidenceKind
from butler_intelligence.domain.experience import Experience, ExperienceKind
from butler_intelligence.domain.link import LinkRelation, MemoryLink
from conftest import T0, make_candidate


def _links(ws: Workspace, ref: str) -> set[tuple[str, str, str]]:
    return {(link.source_ref, link.target_ref, link.relation.value) for link in ws.store.links.for_ref(ref)}


def _episode(ws: Workspace, ref: str, session: str = "s1") -> Experience:
    exp = Experience(
        id=ref, session_id=session, kind=ExperienceKind.TOOL_FAILURE, summary="failed", source="hook", occurred_at=T0
    )
    ws.experiences.add(exp)
    return exp


def test_proposal_and_approval_link_evidence_promotion_and_supersession(ws: Workspace) -> None:
    _episode(ws, "exp_evidence")
    evidence = (Evidence(EvidenceKind.EXPERIENCE, "exp_evidence"), Evidence(EvidenceKind.EXPERIENCE, "exp_gone"))
    first = propose(ws, make_candidate(evidence=evidence))
    assert _links(ws, first.id) == {("exp_evidence", first.id, "evidence_for")}  # a pruned episode is skipped
    v1 = approve(ws, first.id, "alex", "verified rule")
    assert (first.id, v1.id, "promoted_to") in _links(ws, v1.id)
    assert ("exp_evidence", v1.id, "evidence_for") in _links(ws, v1.id)
    second = propose_supersession(
        ws,
        v1.key,
        "MV3 v2",
        "Allow offscreen for audio playback only, nothing more.",
        "agent:test",
        "s2",
        (Evidence(EvidenceKind.COMMIT, "abc"),),
    )
    v2 = approve(ws, second.id, "alex", "updated rule")
    assert (v2.id, v1.id, "supersedes") in _links(ws, v2.id)
    assert (second.id, v2.id, "promoted_to") in _links(ws, v2.id)


def test_reflection_and_phase_review_link_what_they_proposed(ws: Workspace, clock) -> None:
    for i, status in enumerate(("failed", "passed")):
        ws.experiences.add(
            Experience(
                id=f"exp_t{i}",
                session_id="s1",
                kind=ExperienceKind.TEST_RESULT,
                summary="tests",
                source="hook",
                attributes=(("status", status), ("suite", "unit")),
                occurred_at=T0,
            )
        )
    reflection = reflect(ws, "s1")
    [cand] = reflection.candidate_ids
    assert (cand, reflection.id, "derived_from") in _links(ws, reflection.id)
    for session in ("a", "b", "c"):
        ws.experiences.add(
            Experience(
                session_id=session,
                kind=ExperienceKind.TOOL_FAILURE,
                summary="lint failed",
                source="hook",
                attributes=(("command", "bun run lint"),),
                occurred_at=T0,
            )
        )
    clock.advance(days=1)
    review = consolidate(ws, "M3", created_by="alex")
    assert review.candidate_ids
    for cid in review.candidate_ids:
        assert (cid, review.id, "derived_from") in _links(ws, review.id)


def test_links_refuse_pairs_the_memory_model_does_not_allow(ws: Workspace) -> None:
    _episode(ws, "exp_a")
    cand = propose(ws, make_candidate())
    item = approve(ws, cand.id, "alex", "verified rule")
    assert ws.store.links.add(MemoryLink("exp_a", "missing_ref", LinkRelation.EVIDENCE_FOR)) is False
    assert ws.store.links.add(MemoryLink("exp_a", cand.id, LinkRelation.EVIDENCE_FOR)) is True
    assert ws.store.links.add(MemoryLink("exp_a", cand.id, LinkRelation.EVIDENCE_FOR)) is False  # already there
    with pytest.raises(Exception, match="cannot join"), ws.store.transaction():
        ws.store.links.add(MemoryLink("exp_a", item.id, LinkRelation.PROMOTED_TO))


def test_link_validation() -> None:
    with pytest.raises(ValueError, match="itself"):
        MemoryLink("a", "a", LinkRelation.SUPERSEDES)
    with pytest.raises(ValueError, match="source and a target"):
        MemoryLink("", "b", LinkRelation.SUPERSEDES)
    with pytest.raises(ValueError, match="note"):
        MemoryLink("a", "b", LinkRelation.SUPERSEDES, note="x" * 201)
