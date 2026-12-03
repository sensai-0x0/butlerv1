"""Replay experiments (S6): baseline bundle against candidate bundle over a versioned, protected dataset.

Each case runs through the real `butler_runtime.IntelligenceService` in-process with the fake provider (no network,
no keys, no product store): the bundle decides routing, retrieval and prompts exactly as it would in Butler, and a
replay host serves the case's labelled memory. Metrics are computed per bundle and compared: a proposal passes only
if a target metric improves and nothing regresses beyond tolerance, except trade-offs its rule names up front (they
stay visible in the record). Every run carries a reproducibility manifest.
"""

from __future__ import annotations

import asyncio
import hashlib
import json
from collections.abc import Sequence
from dataclasses import dataclass, field
from importlib import resources
from typing import Any

from butler_runtime import __version__ as runtime_version
from butler_runtime.api.messages import ModelRequest, ToolCallProposal
from butler_runtime.api.methods import MemoryItem, MemorySearchResult, ToolProposeResult
from butler_runtime.providers.base import CapabilityRegistry
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.runtime.behaviour import from_document, merge_profiles
from butler_runtime.runtime.intelligence import IntelligenceService
from butler_runtime.runtime.model_router import DEFAULT_PROFILES, FAKE_TIERS, ModelRouter
from sqlalchemy import insert, select

from butler_supervisor import __version__ as supervisor_version
from butler_supervisor.domain.bundles import BehaviourBundle, load_canonical
from butler_supervisor.domain.primitives import EvidenceRef
from butler_supervisor.domain.proposals import ExperimentRun, ImprovementProposal, ReproducibilityManifest
from butler_supervisor.storage.clock import Clock, from_us, system_clock
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES

DATASET = "replay_v1.jsonl"
EVALUATOR_VERSION = "replay-v1"
COST = {"fast": 1.0, "standard": 5.0, "deep": 10.0}  # relative cost units per turn, by tier
# metric → (direction, tolerated worsening, absolute)
METRICS: dict[str, tuple[str, float]] = {
    "retrieval.precision": ("higher", 0.02),
    "retrieval.recall": ("higher", 0.0),
    "retrieval.first_tier_hit": ("higher", 0.0),
    "context.items_per_turn": ("lower", 1.0),
    "cost.relative_per_turn": ("lower", 0.0),
    "routing.capable_share": ("higher", 0.0),
    "errors.rate": ("lower", 0.0),
}
EPSILON = 1e-9


class ExperimentError(Exception):
    """The experiment could not run (wrong proposal, missing bundle, timeout)."""


def dataset_bytes() -> bytes:
    return resources.files("butler_supervisor.evaluation").joinpath(DATASET).read_bytes()


def load_cases(raw: bytes) -> list[dict[str, Any]]:
    return [json.loads(line) for line in raw.decode("utf-8").splitlines() if line.strip()]


class ReplayHost:
    """Serves one case's labelled memory; records which tiers the runtime asked for, in order."""

    def __init__(self, case: dict[str, Any]) -> None:
        self.items = tuple(MemoryItem(id=f"{case['id']}-{n}", snippet=f"{m['tier']} note {n}",
                                      source_ref=f"note:{case['id']}-{n}", sensitivity="normal",
                                      title=f"Note {n}", memory_tier=m["tier"])
                           for n, m in enumerate(case["memory"]))
        self.relevant = {f"{case['id']}-{n}" for n, m in enumerate(case["memory"]) if m["relevant"]}
        self.tiers_asked: tuple[str, ...] = ()

    async def credentials(self, _provider: str) -> str:
        return "unused"

    async def memory_search(self, query: str, limit: int, tiers: Sequence[str] | None = None) -> MemorySearchResult:
        self.tiers_asked = tuple(tiers or ())
        order = {t: i for i, t in enumerate(self.tiers_asked)}
        chosen = sorted((i for i in self.items if i.memory_tier in order), key=lambda i: order[i.memory_tier])
        return MemorySearchResult(items=tuple(chosen[:limit]))

    async def tool_propose(self, call: ToolCallProposal) -> ToolProposeResult:
        return ToolProposeResult(status="denied", output=None)


@dataclass
class Replay:
    metrics: dict[str, float]
    per_case: dict[str, dict[str, float]] = field(default_factory=dict)


def _mean(values: list[float]) -> float:
    return round(sum(values) / len(values), 6) if values else 0.0


async def replay(bundle: BehaviourBundle, cases: Sequence[dict[str, Any]]) -> Replay:
    behaviour = from_document(bundle.model_dump(mode="json", exclude_none=True))
    router = ModelRouter(merge_profiles(dict(DEFAULT_PROFILES), behaviour.profiles),
                         CapabilityRegistry({"fake": FakeProvider()}),
                         tiers=FAKE_TIERS, behaviour=behaviour)
    service = IntelligenceService(router)
    columns: dict[str, list[float]] = {name: [] for name in METRICS}
    per_case: dict[str, dict[str, float]] = {}
    for case in cases:
        host = ReplayHost(case)
        request = ModelRequest.model_validate({
            "requestId": f"replay-{case['id']}", "modelProfile": case["profile"],
            "messages": [{"role": "user", "content": [{"type": "text", "text": case["question"]}]}]})
        try:
            response = await service.generate(request, host)
        except Exception:
            columns["errors.rate"].append(1.0)
            per_case[case["id"]] = {"error": 1.0}
            continue
        sources = {s.id for s in response.sources or ()}
        hits = len(sources & host.relevant)
        row = {"errors.rate": 0.0, "context.items_per_turn": float(len(sources)),
               "cost.relative_per_turn": COST.get(response.tier or "standard", 5.0),
               "routing.capable_share": 1.0 if response.tier in {"standard", "deep"} else 0.0}
        if sources:
            row["retrieval.precision"] = hits / len(sources)
        if host.relevant:
            row["retrieval.recall"] = hits / len(host.relevant)
        if host.tiers_asked:
            row["retrieval.first_tier_hit"] = 1.0 if host.tiers_asked[0] == case["ideal_tier"] else 0.0
        for name, value in row.items():
            columns[name].append(value)
        per_case[case["id"]] = row
    return Replay({name: _mean(values) for name, values in columns.items()}, per_case)


def compare(base: Replay, candidate: Replay, targets: Sequence[str],
            tradeoffs: Sequence[str]) -> tuple[str, tuple[str, ...], tuple[str, ...]]:
    """(result, regressions, worse_cases)."""
    regressions = []
    for name, (direction, tolerance) in METRICS.items():
        delta = candidate.metrics[name] - base.metrics[name]
        worse = -delta if direction == "higher" else delta
        if worse > tolerance + EPSILON and name not in tradeoffs:
            regressions.append(name)
    improved = any((candidate.metrics[t] - base.metrics[t]) * (1 if METRICS[t][0] == "higher" else -1) > EPSILON
                   for t in targets)
    worse_cases = tuple(sorted(
        case for case, row in candidate.per_case.items()
        if any((row.get(m, 0.0) < base.per_case.get(case, {}).get(m, 0.0)) for m in
               ("retrieval.recall", "retrieval.precision"))))
    result = "failed" if regressions else ("passed" if improved else "inconclusive")
    return result, tuple(regressions), worse_cases


class ExperimentRunner:
    def __init__(self, store: Store, records: RecordStore, *, max_cases: int = 500, timeout_s: float = 300.0,
                 clock: Clock = system_clock) -> None:
        self._store = store
        self._records = records
        self._max_cases = max_cases
        self._timeout_s = timeout_s
        self._clock = clock

    def bundle(self, version: str) -> BehaviourBundle:
        table = TABLES["bundle_versions"]
        with self._store.engine.connect() as connection:
            raw = connection.execute(select(table.c.canonical).where(table.c.bundle_version == version)).scalar()
        if raw is None:
            raise ExperimentError("a bundle the proposal names is not stored")
        return load_canonical(raw, version)

    def _record_dataset(self, version: str, cases: int) -> None:
        table = TABLES["dataset_manifests"]
        with self._store.engine.begin() as connection:
            connection.execute(insert(table).prefix_with("OR IGNORE").values(
                dataset_version=version, name=DATASET, created_at_us=self._clock(),
                manifest_json=json.dumps({"file": DATASET, "cases": cases, "evaluator": EVALUATOR_VERSION})))

    def run(self, proposal: ImprovementProposal, targets: Sequence[str],
            tradeoffs: Sequence[str] = ()) -> ExperimentRun:
        if proposal.candidate_bundle_version is None:
            raise ExperimentError("only bundle proposals can be replayed")
        base_version = proposal.baseline_versions.get("bundle")
        if base_version is None:
            raise ExperimentError("the proposal names no baseline bundle")
        base, candidate = self.bundle(base_version), self.bundle(proposal.candidate_bundle_version)
        raw = dataset_bytes()
        cases = load_cases(raw)[: self._max_cases]
        dataset_version = hashlib.sha256(raw).hexdigest()
        self._record_dataset(dataset_version, len(cases))
        started = from_us(self._clock())
        experiment_id = "exp-" + hashlib.sha256(
            f"{proposal.proposal_id}|{proposal.version}|{dataset_version}|{self._clock()}".encode()).hexdigest()[:24]
        try:
            base_run, cand_run = asyncio.run(asyncio.wait_for(self._both(base, candidate, cases), self._timeout_s))
        except TimeoutError as error:
            raise ExperimentError("the experiment ran out of time") from error
        result, regressions, worse = compare(base_run, cand_run, targets, tradeoffs)
        completed = from_us(self._clock())
        run = ExperimentRun(
            experiment_id=experiment_id, proposal_id=proposal.proposal_id, proposal_version=proposal.version,
            diff_hash=proposal.proposed_diff_hash, environment="fixture_fake", started_at=started,
            completed_at=completed, baseline_metrics=base_run.metrics, candidate_metrics=cand_run.metrics,
            regressions=regressions,
            failure_examples=tuple(EvidenceRef(evidence_id=f"{experiment_id}-{n}", source_type="experiment",
                                               source_id=experiment_id, locator=f"case/{case}", observed_at=completed)
                                   for n, case in enumerate(worse[:20])),
            reproducibility_manifest=ReproducibilityManifest(
                runtime_version=runtime_version, supervisor_version=supervisor_version,
                dataset_version=dataset_version, evaluator_version=EVALUATOR_VERSION, provider="fake",
                baseline_bundle_version=base.version(), candidate_bundle_version=candidate.version(),
                cases=len(cases)),
            result=result)
        self._records.add_experiment(run)
        return run

    def history(self, proposal_id: str, limit: int = 16) -> tuple[ExperimentRun, ...]:
        table = TABLES["experiment_runs"]
        with self._store.engine.connect() as connection:
            rows = connection.execute(select(table.c.experiment_id, table.c.record_sealed)
                                      .where(table.c.proposal_id == proposal_id)
                                      .order_by(table.c.started_at_us.desc()).limit(limit)).all()
        return tuple(ExperimentRun.model_validate(json.loads(
            self._store.sealer.open(r.record_sealed, f"experiment_runs:{r.experiment_id}"))) for r in rows)

    @staticmethod
    async def _both(base: BehaviourBundle, candidate: BehaviourBundle,
                    cases: Sequence[dict[str, Any]]) -> tuple[Replay, Replay]:
        return await replay(base, cases), await replay(candidate, cases)
