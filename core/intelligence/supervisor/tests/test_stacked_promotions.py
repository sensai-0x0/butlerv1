"""Known gaps after S9, stacked promotions: candidates start from the bundle Butler runs now, so a second change
builds on the first instead of undoing it, and no bundle change is drafted while a promotion is still monitored."""

from __future__ import annotations

from butler_supervisor.application.bundles import baseline
from butler_supervisor.application.governance import Governance, active_bundle, promotion_under_watch
from butler_supervisor.application.improve import Improver
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.records import RecordStore
from test_governance import NOW, POLICY, PUBLIC, Clock, promotion, sign, waiting  # noqa: F401 - fixture
from test_proposals import saved


def test_before_any_promotion_candidates_start_from_the_default(store: Store) -> None:
    assert active_bundle(store) == baseline()
    assert not promotion_under_watch(store)


def test_a_second_change_builds_on_the_promoted_bundle(store: Store, waiting: ImprovementProposal) -> None:  # noqa: F811
    governance = Governance(store, POLICY, PUBLIC, Clock())
    approval = sign(waiting)
    governance.record_approval(approval)
    monitored = governance.record_deployment(promotion(waiting, approval))
    assert monitored.status == "monitoring" and promotion_under_watch(store)
    assert active_bundle(store).version() == waiting.candidate_bundle_version

    improver = Improver(store, POLICY, "experiment", Clock())
    assert improver.after_reflection(saved(store, "empty_memory")) == ()  # held while the verdict is pending

    governance.proposals.save(governance.proposals_transition(monitored, "accepted", actor="supervisor"))
    assert not promotion_under_watch(store)
    (second,) = improver.after_reflection(saved(store, "empty_memory"))
    assert second.baseline_versions["bundle"] == waiting.candidate_bundle_version
    candidate = governance.bundle_bytes(second.candidate_bundle_version)
    assert f'"parent_version":"{waiting.candidate_bundle_version}"'.encode() in candidate
    # the first change is still in the second candidate: it was not silently undone
    first_change = waiting.proposed_changes[0]
    assert active_bundle(store).model_dump(mode="json")["retrieval_plan"]["per_tier_quota"] == first_change.value
    assert f'"per_tier_quota":{first_change.value}'.encode() in candidate
    assert RecordStore(store).count("bundle_versions") == 3  # default, first candidate, second candidate
