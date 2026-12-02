import pytest

from butler_intelligence.domain.approval import Verdict
from butler_intelligence.domain.candidate import CandidateStatus
from butler_intelligence.governance import GovernanceError
from butler_intelligence.governance.approval import decide, materialize
from butler_intelligence.governance.policy import is_human_reviewer, validate_candidate
from butler_intelligence.governance.provenance import build_provenance, describe
from butler_intelligence.governance.versioning import active_item, content_hash, lineage, next_version
from conftest import make_candidate


def test_valid_candidate_has_no_violations() -> None:
    assert validate_candidate(make_candidate()) == []


@pytest.mark.parametrize(
    ("overrides", "fragment"),
    [
        ({"key": "Bad Key"}, "key must be"),
        ({"title": ""}, "title is required"),
        ({"body": "short"}, "body must be"),
        ({"evidence": ()}, "evidence"),
        ({"confidence": 1.5}, "confidence"),
        ({"proposed_by": " "}, "proposed_by"),
        ({"body": "use token ghp_" + "a" * 36 + " here please"}, "secret"),
        ({"scope": ("/abs/path",)}, "repo-relative"),
        ({"scope": ("a/../b",)}, "repo-relative"),
        ({"scope": tuple(f"p{i}/" for i in range(11))}, "at most"),
    ],
)
def test_policy_violations(overrides: dict, fragment: str) -> None:
    problems = validate_candidate(make_candidate(**overrides))
    assert any(fragment in p for p in problems), problems


@pytest.mark.parametrize(
    ("reviewer", "human"),
    [("alex", True), ("", False), ("agent:x", False), ("Claude", False), ("subagent:y", False)],
)
def test_human_reviewer(reviewer: str, human: bool) -> None:
    assert is_human_reviewer(reviewer) is human


def test_decide_approve_and_materialize() -> None:
    cand = make_candidate()
    decision, updated = decide(cand, Verdict.APPROVE, "alex", "matches the rule doc")
    assert updated.status is CandidateStatus.APPROVED
    assert cand.status is CandidateStatus.PENDING  # original untouched
    item = materialize(updated, decision, version=1)
    assert item.provenance.approved_by == "alex"
    assert item.provenance.content_hash == content_hash(cand.title, cand.body, cand.scope)
    assert "approved by alex" in describe(item.provenance)


@pytest.mark.parametrize(
    ("reviewer", "rationale", "match"),
    [("agent:bot", "looks fine", "human reviewer"), ("alex", "ok", "rationale")],
)
def test_decide_guards(reviewer: str, rationale: str, match: str) -> None:
    with pytest.raises(GovernanceError, match=match):
        decide(make_candidate(), Verdict.APPROVE, reviewer, rationale)


def test_cannot_decide_twice_or_approve_invalid() -> None:
    _, done = decide(make_candidate(), Verdict.REJECT, "alex", "not needed")
    with pytest.raises(GovernanceError, match="already"):
        decide(done, Verdict.APPROVE, "alex", "changed mind")
    with pytest.raises(GovernanceError, match="fails policy"):
        decide(make_candidate(evidence=()), Verdict.APPROVE, "alex", "approve anyway")


def test_reject_cannot_materialize() -> None:
    cand = make_candidate()
    decision, updated = decide(cand, Verdict.REJECT, "alex", "duplicate")
    with pytest.raises(GovernanceError):
        materialize(updated, decision, version=1)


def test_provenance_requires_matching_candidate() -> None:
    decision, _ = decide(make_candidate(), Verdict.APPROVE, "alex", "fine rule")
    with pytest.raises(ValueError, match="does not belong"):
        build_provenance(make_candidate(), decision)


def test_versioning_helpers() -> None:
    cand = make_candidate()
    d, up = decide(cand, Verdict.APPROVE, "alex", "fine rule")
    v1 = materialize(up, d, version=1)
    v2 = materialize(up, d, version=2, supersedes=v1.id)
    old = v1.superseded(v2.id)
    assert next_version([]) == 1 and next_version([old, v2]) == 3
    assert active_item([old, v2]) == v2
    assert active_item([old]) is None
    assert [i.version for i in lineage([v2, old])] == [1, 2]
    with pytest.raises(ValueError, match="Invariant"):
        active_item([v1, v2])
    assert v1.retired().is_active is False
