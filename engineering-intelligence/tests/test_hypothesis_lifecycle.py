"""Phase 4: hypotheses have a full lifecycle; investigation is open to agents, promotion only to people."""

from __future__ import annotations

import pytest

from butler_intelligence.application import Workspace
from butler_intelligence.application.approve_knowledge import approve, reject
from butler_intelligence.application.investigate_hypothesis import (
    add_evidence,
    investigate,
    record_result,
    refute,
    support,
)
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.domain.candidate import UNDECIDED, CandidateStatus
from butler_intelligence.domain.experience import Experience, ExperienceKind
from butler_intelligence.domain.hypothesis import NoteKind, can_transition
from butler_intelligence.governance import GovernanceError
from conftest import T0, make_candidate

AGENT = "agent:investigator"


def _episode(ws: Workspace, ref: str) -> None:
    ws.experiences.add(
        Experience(
            id=ref, session_id="s1", kind=ExperienceKind.TEST_RESULT, summary="tests", source="hook", occurred_at=T0
        )
    )


def _links(ws: Workspace, ref: str) -> set[tuple[str, str, str]]:
    return {(x.source_ref, x.target_ref, x.relation.value) for x in ws.store.links.for_ref(ref)}


def test_transition_table() -> None:
    S = CandidateStatus
    assert can_transition(S.PENDING, S.INVESTIGATING) and can_transition(S.INVESTIGATING, S.SUPPORTED)
    assert not can_transition(S.PENDING, S.SUPPORTED) and can_transition(S.PENDING, S.APPROVED)
    assert can_transition(S.SUPPORTED, S.APPROVED) and can_transition(S.REFUTED, S.REJECTED)
    assert not can_transition(S.REFUTED, S.APPROVED)  # never promote what the evidence refuted
    assert not can_transition(S.APPROVED, S.INVESTIGATING) and not can_transition(S.REJECTED, S.PENDING)
    assert set(UNDECIDED) == {S.PENDING, S.INVESTIGATING, S.SUPPORTED, S.REFUTED}


def test_investigate_support_and_promote(ws: Workspace) -> None:
    _episode(ws, "exp_pass")
    cand = propose(ws, make_candidate())
    started = investigate(ws, cand.id, AGENT, "Run the MV3 permission audit against the manifest.")
    assert started.status is CandidateStatus.INVESTIGATING
    assert started.verification_method.startswith("Run the MV3")
    record_result(ws, cand.id, AGENT, "Audit passed on 3 manifests; no forbidden permissions.")
    supported = support(ws, cand.id, AGENT, "Audit agrees with the rule.", evidence=("exp_pass",))
    assert supported.status is CandidateStatus.SUPPORTED
    assert ("exp_pass", cand.id, "evidence_for") in _links(ws, cand.id)
    item = approve(ws, cand.id, "alex", "supported by the audit")
    assert ws.candidates.get(cand.id).status is CandidateStatus.APPROVED
    assert (cand.id, item.id, "promoted_to") in _links(ws, item.id)
    notes = ws.store.hypothesis_notes.for_hypothesis(cand.id)
    assert [(n.kind, n.status_to) for n in notes] == [
        (NoteKind.STATUS, CandidateStatus.INVESTIGATING),
        (NoteKind.RESULT, None),
        (NoteKind.STATUS, CandidateStatus.SUPPORTED),
    ]
    assert notes[0].recorded_by == AGENT


def test_refuted_hypotheses_cannot_be_promoted(ws: Workspace) -> None:
    _episode(ws, "exp_fail")
    cand = propose(ws, make_candidate())
    investigate(ws, cand.id, AGENT, "Check the shipped manifest.")
    refute(ws, cand.id, AGENT, "Manifest still requests tabs; the rule is not followed.", evidence=("exp_fail",))
    assert ("exp_fail", cand.id, "evidence_against") in _links(ws, cand.id)
    with pytest.raises(GovernanceError, match="refuted"):
        approve(ws, cand.id, "alex", "approve anyway")
    decision = reject(ws, cand.id, "alex", "refuted by the audit")
    assert decision.verdict.value == "reject"
    with pytest.raises(GovernanceError, match="already rejected"):
        investigate(ws, cand.id, AGENT, "try again")


def test_evidence_can_be_added_either_way_and_queue_lists_all_undecided(ws: Workspace) -> None:
    _episode(ws, "exp_a")
    _episode(ws, "exp_b")
    open_one = propose(ws, make_candidate())
    looked_at = propose(ws, make_candidate(key="pitfall/flaky-bridge", title="Flaky bridge", body="y" * 40))
    investigate(ws, looked_at.id, AGENT, "Re-run the bridge test 20 times.")
    assert add_evidence(ws, open_one.id, "exp_a", against=False) is True
    assert add_evidence(ws, open_one.id, "exp_b", against=True) is True
    assert add_evidence(ws, open_one.id, "exp_missing", against=True) is False
    assert {x[2] for x in _links(ws, open_one.id)} == {"evidence_for", "evidence_against"}
    assert {c.id for c in ws.candidates.list()} == {open_one.id, looked_at.id}
    assert [c.id for c in ws.candidates.list(CandidateStatus.INVESTIGATING)] == [looked_at.id]


def test_investigation_input_is_validated(ws: Workspace) -> None:
    cand = propose(ws, make_candidate())
    with pytest.raises(GovernanceError, match="verification method"):
        investigate(ws, cand.id, AGENT, "  ")
    with pytest.raises(GovernanceError, match="unknown hypothesis"):
        support(ws, "cand_missing", AGENT, "because")
    with pytest.raises(GovernanceError, match="note"):
        record_result(ws, cand.id, AGENT, "x" * 501)
    with pytest.raises(GovernanceError, match="secret"):
        record_result(ws, cand.id, AGENT, "token " + "AKIA" + "ABCDEFGHIJKLMNOP")
    with pytest.raises(GovernanceError, match="cannot move"):
        support(ws, cand.id, AGENT, "skipping the investigation")  # support needs an investigation first


@pytest.mark.postgres
def test_database_enforces_the_lifecycle_and_who_decides(pg_url: str, tmp_path, clock) -> None:
    import itertools

    import psycopg

    from butler_intelligence.application import open_workspace
    from butler_intelligence.config import load_config
    from butler_intelligence.domain.hypothesis import TRANSITIONS

    config = load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path), "BUTLER_INTEL_DATABASE_URL": pg_url})
    with open_workspace(config, clock=clock) as ws:
        conn = ws.store.conn
        for a, b in itertools.product(CandidateStatus, CandidateStatus):
            allowed = conn.execute(
                "SELECT butler_intel.hypothesis_transition_allowed(%s, %s) AS ok", (a.value, b.value)
            ).fetchone()["ok"]
            assert allowed == (b in TRANSITIONS[a]), (a, b)
        cand = propose(ws, make_candidate())
        with conn.transaction():
            conn.execute("SET LOCAL ROLE butler_intel_agent")
            conn.execute("UPDATE butler_intel.hypotheses SET status = 'investigating' WHERE id = %s", (cand.id,))
        with pytest.raises(psycopg.errors.InsufficientPrivilege, match="only a reviewer"), conn.transaction():
            conn.execute("SET LOCAL ROLE butler_intel_agent")
            conn.execute("UPDATE butler_intel.hypotheses SET status = 'approved' WHERE id = %s", (cand.id,))
        with pytest.raises(psycopg.errors.CheckViolation, match="cannot move"):
            conn.execute("UPDATE butler_intel.hypotheses SET status = 'pending' WHERE id = %s", (cand.id,))
        record_result(ws, cand.id, AGENT, "Audit run recorded.")  # a row for the append-only trigger to protect
        with pytest.raises(psycopg.errors.InsufficientPrivilege):
            conn.execute("DELETE FROM butler_intel.hypothesis_notes")
