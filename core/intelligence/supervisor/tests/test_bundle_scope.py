"""Known gaps after S9, bundle scope: what each approval class may change, enforced on the documents."""

from __future__ import annotations

from pathlib import Path
from typing import Any

import pytest

from butler_supervisor.application.bundles import CandidateError, apply_changes, baseline
from butler_supervisor.application.governance import Governance, GovernanceError
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.scope import scope_problem
from butler_supervisor.domain.bundles import BehaviourBundle
from butler_supervisor.domain.proposals import ChangeOp, ImprovementProposal
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.records import RecordStore
from test_governance import POLICY, PUBLIC, Clock, promotion, sign, waiting  # noqa: F401 - fixture

FLASH = [{"provider": "gemini", "model": "gemini-2.5-flash"}]


def changed(*ops: tuple[str, str, Any]) -> BehaviourBundle:
    try:
        return apply_changes(baseline(), tuple(ChangeOp(op=o, path=p, value=v) for o, p, v in ops))
    except CandidateError:  # the runtime refuses it too; build it by hand to check the scope on its own
        document = baseline().model_dump(mode="json", exclude_none=True)
        for _op, path, value in ops:
            *parents, key = path.strip("/").split("/")
            node = document
            for part in parents:
                node = node[part]
            node[key] = value
        return BehaviourBundle.model_validate(document)


ALLOWED = [
    ("bundle.low", [("replace", "/retrieval_plan/per_tier_quota", 2)]),
    ("bundle.low", [("add", "/supervision_defaults/chat", "card")]),
    ("bundle.routing", [("replace", "/profiles/chat.default", {"max_output_tokens": 16000, "tier": "standard"})]),
    ("bundle.routing", [("replace", "/tiers/fast", FLASH)]),
]
REFUSED = [
    ("bundle.low", [("replace", "/tiers/fast", FLASH)], "cannot change tiers"),
    ("bundle.prompt_select", [("replace", "/retrieval_plan/per_tier_quota", 2)], "cannot change retrieval_plan"),
    ("bundle.routing", [("replace", "/profiles/supervise.reflect", {"max_output_tokens": 4000, "tier": "deep"})],
     "Supervisor's own profiles"),
    ("bundle.routing", [("replace", "/profiles/chat.default", {"max_output_tokens": 64000})],
     "output-token limits"),
    ("bundle.routing", [("add", "/profiles/chat.extra", {"max_output_tokens": 10})], "add or remove profiles"),
    ("bundle.low", [("replace", "/guardrails", [{"metric": "error_rate", "comparator": "max_value",
                                                 "threshold": 1.0, "window_turns": 5}])], "guardrails"),
    ("repo", [("replace", "/retrieval_plan/per_tier_quota", 2)], "does not change a bundle"),
]


@pytest.mark.parametrize(("approval_class", "ops"), ALLOWED)
def test_each_class_may_change_its_own_area(approval_class: str, ops: list) -> None:
    assert scope_problem(approval_class, baseline(), changed(*ops)) is None


@pytest.mark.parametrize(("approval_class", "ops", "reason"), REFUSED)
def test_everything_else_is_refused(approval_class: str, ops: list, reason: str) -> None:
    assert reason in (scope_problem(approval_class, baseline(), changed(*ops)) or "")


def test_supervision_can_be_raised_never_lowered_and_models_must_be_shipped() -> None:
    carded = changed(("add", "/supervision_defaults/chat", "card"))
    lowered = apply_changes(carded, (ChangeOp(op="replace", path="/supervision_defaults/chat", value="none"),))
    removed = apply_changes(carded, (ChangeOp(op="remove", path="/supervision_defaults/chat"),))
    for candidate in (lowered, removed):
        assert "never lower" in (scope_problem("bundle.low", carded, candidate) or "")
    document = baseline().model_dump(mode="json", exclude_none=True)
    document["tiers"]["deep"] = [{"provider": "anthropic", "model": "claude-unreleased-9"}]
    unshipped = BehaviourBundle.model_validate(document)  # the Supervisor's schema alone would accept it
    assert "Butler ships with" in (scope_problem("bundle.routing", baseline(), unshipped) or "")


def test_policy_refused_areas_come_from_policy_json(tmp_path: Path) -> None:
    path = tmp_path / "policy.json"
    path.write_text('{"refusedChangeAreas": ["privacy"]}')
    assert SupervisorPolicy.load(path).refused_change_areas == ("privacy",)
    assert "guardrails" in SupervisorPolicy().refused_change_areas


def test_a_promotion_outside_its_class_is_refused(store: Store, waiting: ImprovementProposal) -> None:  # noqa: F811
    """A tampered store: the candidate recorded for a bundle.low proposal reaches into the tier table."""
    governance = Governance(store, POLICY, PUBLIC, Clock())
    approval = sign(waiting)
    governance.record_approval(approval)
    sneaky = changed(("replace", "/tiers/fast", FLASH))
    RecordStore(store).add_bundle(sneaky, origin="candidate")
    proposal = governance.proposals.latest(waiting.proposal_id)
    forged = proposal.model_copy(update={"candidate_bundle_version": sneaky.version()})
    governance.proposals.save(forged)
    with pytest.raises(GovernanceError, match="cannot change tiers"):
        governance.record_deployment(promotion(forged, approval))
