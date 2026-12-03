"""Improvement proposals (S6): drafted deterministically from substantiated findings, moved only along legal paths.

Bundle-level proposals carry a candidate bundle and must pass a replay experiment before a person sees them.
Repo-level proposals (new prompt text, workflow, tools, provider reliability) are report-only: they are never staged
or promoted in the app. The Supervisor can move a proposal as far as `awaiting_approval`; approving, staging,
promoting and rolling back are governance (Swift, after Touch ID).
"""

from __future__ import annotations

import hashlib
from collections.abc import Callable
from dataclasses import dataclass
from datetime import datetime

from sqlalchemy import func, select

from butler_supervisor.application.bundles import CandidateError, apply_changes, baseline
from butler_supervisor.application.policy import DEFAULT_REFUSED_AREAS
from butler_supervisor.application.scope import scope_problem
from butler_supervisor.application.detectors import DETECTORS, Detector
from butler_supervisor.domain.bundles import BehaviourBundle
from butler_supervisor.domain.proposals import ChangeOp, ImprovementProposal, PriorityScore, diff_hash
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.storage.clock import Clock, from_us, system_clock
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES

TRANSITIONS: dict[str, frozenset[str]] = {
    "identified": frozenset({"investigating", "proposed", "withdrawn"}),
    "investigating": frozenset({"proposed", "withdrawn", "rejected"}),
    # proposed → awaiting_approval is only for memory.lifecycle, which AUTHORITY.md exempts from experiments.
    "proposed": frozenset({"awaiting_evaluation", "awaiting_approval", "withdrawn", "superseded", "rejected"}),
    "awaiting_evaluation": frozenset({"evaluating", "withdrawn", "superseded"}),
    "evaluating": frozenset({"awaiting_approval", "blocked", "awaiting_evaluation"}),
    "blocked": frozenset({"proposed", "withdrawn", "superseded"}),
    "awaiting_approval": frozenset({"approved", "rejected", "proposed", "withdrawn", "superseded"}),
    "approved": frozenset({"staged", "accepted", "withdrawn"}),  # accepted directly: an applied memory change
    "staged": frozenset({"promoted", "withdrawn"}),
    "promoted": frozenset({"monitoring"}),
    "monitoring": frozenset({"accepted", "rolled_back"}),
    "rolled_back": frozenset({"superseded"}),
}
TERMINAL = frozenset({"rejected", "withdrawn", "superseded", "accepted"})
# Classes that skip evaluation (deterministic changes; AUTHORITY.md "Experiment required: No").
NO_EXPERIMENT_CLASSES = frozenset({"memory.lifecycle"})
# A person decides these, through Swift (S7). The Supervisor never can.
# "accepted" is not here: it follows a person's approval (a clean monitoring window, or an applied memory
# change), so the Supervisor may record it; every path to it passes through "approved".
GOVERNANCE_ONLY = frozenset({"approved", "staged", "promoted", "monitoring", "rolled_back"})


class TransitionError(ValueError):
    pass


def transition(proposal: ImprovementProposal, to: str, now: datetime, *,
               actor: str = "supervisor") -> ImprovementProposal:
    """The proposal in its new state, re-validated against the contract (repo proposals never reach in-app states)."""
    if to not in TRANSITIONS.get(proposal.status, frozenset()):
        raise TransitionError(f"{proposal.status} → {to} is not a legal transition")
    person_only = to in GOVERNANCE_ONLY or (proposal.status == "awaiting_approval" and to == "rejected")
    if actor == "supervisor" and person_only:
        raise TransitionError(f"only a person can move a proposal to {to}")
    if to == "awaiting_evaluation" and proposal.candidate_bundle_version is None:
        raise TransitionError("only bundle proposals are evaluated in the app")
    if to == "staged" and proposal.candidate_bundle_version is None:
        raise TransitionError("only bundle proposals are staged")
    if proposal.status == "approved" and to == "accepted" \
            and proposal.approval_class not in NO_EXPERIMENT_CLASSES:
        raise TransitionError("a bundle is accepted only after promotion and monitoring")
    if proposal.status == "proposed" and to == "awaiting_approval" \
            and proposal.approval_class not in NO_EXPERIMENT_CLASSES:
        raise TransitionError(f"{proposal.approval_class} proposals need a passing experiment first")
    # Back to `proposed` is a new round of review: a new version, so the last round's experiments and decisions
    # (bound to the old version) no longer count.
    version = proposal.version + 1 if to == "proposed" else proposal.version
    return ImprovementProposal.model_validate(proposal.model_dump() | {"status": to, "updated_at": now,
                                                                       "version": version})


# --- drafting rules -------------------------------------------------------------------------------------------

Changes = Callable[[BehaviourBundle], tuple[ChangeOp, ...]]


@dataclass(frozen=True)
class Rule:
    proposal_type: str
    approval_class: str
    title: str
    changes: Changes
    benefit: str
    risk: str
    targets: tuple[str, ...] = ()  # metrics the experiment must improve
    accepted_tradeoffs: tuple[str, ...] = ()  # metrics allowed to get worse, shown to the person


def _quota_down(bundle: BehaviourBundle) -> tuple[ChangeOp, ...]:
    quota = bundle.retrieval_plan.per_tier_quota
    return () if quota <= 1 else (ChangeOp(op="replace", path="/retrieval_plan/per_tier_quota", value=quota - 1),)


def _procedural_cues_off(bundle: BehaviourBundle) -> tuple[ChangeOp, ...]:
    if not bundle.retrieval_plan.procedural_cues:
        return ()
    return (ChangeOp(op="replace", path="/retrieval_plan/procedural_cues", value=False),)


def _chat_reads_procedures(bundle: BehaviourBundle) -> tuple[ChangeOp, ...]:
    tiers = list(bundle.retrieval_plan.family_tiers.get("chat", ()))
    if not tiers or "procedural" in tiers:
        return ()
    return (ChangeOp(op="replace", path="/retrieval_plan/family_tiers/chat", value=[*tiers, "procedural"]),)


def _chat_standard(bundle: BehaviourBundle) -> tuple[ChangeOp, ...]:
    spec = bundle.profiles.get("chat.default")
    if spec is None or spec.tier == "standard":
        return ()
    return (ChangeOp(op="replace", path="/profiles/chat.default",
                     value={"max_output_tokens": spec.max_output_tokens, "tier": "standard"}),)


def _repo(area: str, what: str) -> Changes:
    return lambda _bundle: (ChangeOp(op="add", path=f"/repo/{area}", value=what),)


RULES: dict[str, Rule] = {
    "sources_not_cited": Rule("retrieval_update", "bundle.low", "Retrieve fewer items per memory tier", _quota_down,
                              "Answers get context they actually use.", "A useful item may be left out.",
                              targets=("retrieval.precision",)),
    "procedural_unused": Rule("retrieval_update", "bundle.low", "Stop putting procedures first on wording cues",
                              _procedural_cues_off, "Procedures stop crowding out facts.",
                              "Real procedural questions may lose their procedures.",
                              targets=("retrieval.precision",)),
    "empty_memory": Rule("retrieval_update", "bundle.low", "Let chat read procedural memory", _chat_reads_procedures,
                         "Fewer searches come back empty.", "More context per turn.", targets=("retrieval.recall",)),
    "answers_retried": Rule("agent_routing_change", "bundle.routing", "Answer chat on the standard tier",
                            _chat_standard, "Fewer answers need a retry or the larger model.",
                            "Each chat turn costs more.", targets=("routing.capable_share",),
                            accepted_tradeoffs=("cost.relative_per_turn",)),
    "call_failures": Rule("architecture_change", "repo", "Investigate failing model calls",
                          _repo("runtime/providers", "Review provider timeouts and fallback order"),
                          "Fewer failed answers.", "Needs a code change and its own tests."),
    "card_failures": Rule("prompt_update", "repo", "Write a new reasoning-card prompt version",
                          _repo("prompts/reflect", "Draft reflect-v2 and evaluate it against reflect-v1"),
                          "More answers get a usable reasoning card.", "A new prompt needs its own evaluation."),
    "answers_stopped": Rule("workflow_update", "repo", "Look at why answers are stopped",
                            _repo("workflows/conversation", "Review answer length and streaming"),
                            "Fewer abandoned answers.", "May need UX changes."),
    "tools_refused": Rule("skill_update", "repo", "Review the tools the model proposes",
                          _repo("tools/registry", "Align tool descriptions with what the registry allows"),
                          "Fewer refused tool calls.", "Tool changes need their own review."),
}
_BY_SIGNATURE: dict[str, Detector] = {}


def detector_for(finding: Finding) -> Detector | None:
    if not _BY_SIGNATURE:
        from butler_supervisor.domain.primitives import sha256_hex

        for d in DETECTORS:
            _BY_SIGNATURE[sha256_hex({"category": d.category, "component": d.component, "pattern": d.name})] = d
    return _BY_SIGNATURE.get(finding.signature)


class ProposalBook:
    def __init__(self, store: Store, records: RecordStore, clock: Clock = system_clock) -> None:
        self._store = store
        self._records = records
        self._clock = clock

    def save(self, proposal: ImprovementProposal, correlation_id: str = "supervisor") -> ImprovementProposal:
        self._records.save(proposal, correlation_id)
        return proposal

    def move(self, proposal: ImprovementProposal, to: str) -> ImprovementProposal:
        return self.save(transition(proposal, to, from_us(self._clock())), proposal.proposal_id)

    def latest(self, proposal_id: str) -> ImprovementProposal | None:
        return self._records.latest(ImprovementProposal, proposal_id)

    def all_latest(self, status: str | None = None, limit: int = 200) -> list[ImprovementProposal]:
        table = TABLES["improvement_proposals"]
        newest = select(table.c.proposal_id, func.max(table.c.revision).label("rev")).group_by(
            table.c.proposal_id).subquery()
        query = select(table.c.proposal_id).join(newest, (table.c.proposal_id == newest.c.proposal_id)
                                                 & (table.c.revision == newest.c.rev))
        if status is not None:
            query = query.where(table.c.status == status)
        with self._store.connect() as connection:
            ids = connection.execute(query.order_by(table.c.created_at_us.desc()).limit(limit)).scalars().all()
        return [p for i in ids if (p := self.latest(i)) is not None]

    def draft(self, finding: Finding, base: BehaviourBundle | None = None, *, hold_bundles: bool = False,
              refused_areas: tuple[str, ...] = DEFAULT_REFUSED_AREAS) -> ImprovementProposal | None:
        """A new proposal for a substantiated finding, or None (no rule, nothing to change, already proposed, or a
        bundle change held while another promotion is monitored). `base` is the bundle Butler runs now."""
        detector = detector_for(finding)
        rule = RULES.get(detector.name) if detector else None
        if finding.status != "substantiated" or rule is None:
            return None
        if hold_bundles and rule.approval_class.startswith("bundle."):
            return None
        base = base or baseline()
        changes = rule.changes(base)
        if not changes:
            return None
        proposal_id = "prp-" + hashlib.sha256(f"{finding.finding_id}|{diff_hash(changes)}".encode()).hexdigest()[:24]
        if self.latest(proposal_id) is not None:
            return None
        candidate = None
        if rule.approval_class.startswith("bundle."):
            try:
                candidate = apply_changes(base, changes)
            except CandidateError:
                return None
            if scope_problem(rule.approval_class, base, candidate, refused_areas) is not None:
                return None  # outside what this class may change: never drafted
            self._records.add_bundle(candidate, origin="candidate")
        now = from_us(self._clock())
        is_bundle = candidate is not None
        proposal = ImprovementProposal(
            proposal_id=proposal_id, workspace_id=self._store.workspace_id, proposal_type=rule.proposal_type,
            approval_class=rule.approval_class, title=rule.title,
            problem_statement=f"{finding.title}. {finding.description}",
            supporting_findings=(finding.finding_id,), supporting_evidence=finding.evidence[:64],
            affected_components=finding.affected_components, baseline_versions={"bundle": base.version()},
            proposed_changes=changes, proposed_diff_hash=diff_hash(changes),
            candidate_bundle_version=candidate.version() if candidate else None,
            expected_benefits=(rule.benefit,), expected_risks=(rule.risk,), confidence=finding.confidence,
            priority=PriorityScore(impact=round(min(1.0, 0.3 + 0.1 * len(finding.supporting_reflections)), 2),
                                   confidence=finding.confidence, risk=0.2 if is_bundle else 0.5,
                                   effort=0.1 if is_bundle else 0.6, reversibility=1.0 if is_bundle else 0.4,
                                   alignment=0.8),
            impact="medium", implementation_complexity="low" if is_bundle else "medium",
            evaluation_plan_id="replay-v1" if is_bundle else "repo-review",
            rollback_plan=("Swift restores the previous bundle version and restarts the runtime." if is_bundle
                           else "Revert the repository change."),
            status="proposed", proposer_id="supervisor", created_at=now, updated_at=now, version=1)
        return self.save(proposal, finding.finding_id)
