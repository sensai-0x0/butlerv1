"""From findings to evaluated proposals (S6): draft, then replay, then hand to the person (or block).

Runs after a reflection when the mode allows it (`create_proposals`, `run_experiments`), and on request through
`supervisor.experiment.run`. Proposal states only ever move along `proposals.TRANSITIONS`; nothing here approves.
"""

from __future__ import annotations

from collections.abc import Iterable

from butler_supervisor.application.experiments import ExperimentError, ExperimentRunner
from butler_supervisor.application.governance import active_bundle, promotion_under_watch
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.proposals import RULES, ProposalBook, Rule, detector_for
from butler_supervisor.domain.proposals import ExperimentRun, ImprovementProposal
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.storage.clock import Clock, system_clock
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.records import RecordStore

EVALUABLE = frozenset({"proposed", "awaiting_evaluation"})


class Improver:
    def __init__(self, store: Store, policy: SupervisorPolicy, mode: str, clock: Clock = system_clock) -> None:
        self._store = store
        self._policy = policy
        self._mode = mode
        self._records = RecordStore(store, clock)
        self.proposals = ProposalBook(store, self._records, clock)
        self._runner = ExperimentRunner(store, self._records, max_cases=policy.experiment_cases_max,
                                        timeout_s=policy.experiment_timeout_seconds, clock=clock)

    def rule(self, proposal: ImprovementProposal) -> Rule | None:
        for finding_id in proposal.supporting_findings:
            finding = self._records.latest(Finding, finding_id)
            detector = detector_for(finding) if finding else None
            if detector is not None and detector.name in RULES:
                return RULES[detector.name]
        return None

    def after_reflection(self, findings: Iterable[Finding]) -> tuple[ImprovementProposal, ...]:
        if not self._policy.allows(self._mode, "create_proposals"):
            return ()
        base = active_bundle(self._store)
        if base.parent_version is None:
            self._records.add_bundle(base, origin="baseline")
        # While a promotion is monitored, a second bundle change would blur its verdict: wait for it.
        hold_bundles = promotion_under_watch(self._store)
        drafted = tuple(p for f in findings
                        if (p := self.proposals.draft(f, base, hold_bundles=hold_bundles,
                                                      refused_areas=self._policy.refused_change_areas)) is not None)
        if self._policy.allows(self._mode, "run_experiments"):
            for proposal in drafted:
                if proposal.candidate_bundle_version is not None:
                    self.evaluate(proposal.proposal_id)
        return drafted

    def evaluate(self, proposal_id: str) -> ExperimentRun:
        """Replay a bundle proposal; it ends `awaiting_approval` if it passed, `blocked` otherwise."""
        if not self._policy.allows(self._mode, "run_experiments"):
            raise PermissionError("experiments are not allowed in this mode")
        proposal = self.proposals.latest(proposal_id)
        if proposal is None:
            raise LookupError(proposal_id)
        if proposal.status not in EVALUABLE or proposal.candidate_bundle_version is None:
            raise ExperimentError(f"a {proposal.status} proposal cannot be evaluated")
        rule = self.rule(proposal)
        if proposal.status == "proposed":
            proposal = self.proposals.move(proposal, "awaiting_evaluation")
        proposal = self.proposals.move(proposal, "evaluating")
        try:
            run = self._runner.run(proposal, rule.targets if rule else (), rule.accepted_tradeoffs if rule else ())
        except ExperimentError:
            self.proposals.move(proposal, "awaiting_evaluation")  # nothing was decided; it can be tried again
            raise
        self.proposals.move(proposal, "awaiting_approval" if run.result == "passed" else "blocked")
        return run
