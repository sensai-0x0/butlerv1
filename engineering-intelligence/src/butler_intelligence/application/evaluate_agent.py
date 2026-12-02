"""Use case: evaluate retrieval quality on a dataset and summarize agent session health."""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import replace
from pathlib import Path

from ..domain.evaluation import EvalCase, EvalReport
from ..domain.experience import ExperienceKind
from ..evaluation.datasets import load_dataset
from ..evaluation.runner import DEFAULT_THRESHOLDS, run
from . import Workspace
from .retrieve_context import retrieve

HEALTH_WINDOW = 500


def evaluate_retrieval(
    ws: Workspace,
    dataset_path: Path,
    k: int = 5,
    thresholds: Mapping[str, float] = DEFAULT_THRESHOLDS,
    persist: bool = True,
) -> tuple[EvalReport, list[str]]:
    cases = load_dataset(dataset_path)

    def retrieve_keys(case: EvalCase, top_k: int) -> list[str]:
        return [s.item.key for s in retrieve(ws, case.query, path=case.path, limit=top_k)]

    name = dataset_path.stem
    previous = ws.evaluations.previous_metrics(name)
    report, reasons = run(name, cases, retrieve_keys, k=k, thresholds=thresholds, previous=previous)
    report = replace(report, created_at=ws.clock())
    if persist:
        ws.evaluations.add(report)
    return report, reasons


def session_health(ws: Workspace, session_id: str | None = None) -> dict[str, float]:
    exps = ws.experiences.for_session(session_id) if session_id else ws.experiences.recent(HEALTH_WINDOW)
    tool_events = [e for e in exps if e.kind in (ExperienceKind.TOOL_USE, ExperienceKind.TOOL_FAILURE)]
    tests = [e for e in exps if e.kind is ExperienceKind.TEST_RESULT]
    failures = sum(1 for e in tool_events if e.kind is ExperienceKind.TOOL_FAILURE)
    passed_tests = sum(1 for e in tests if e.attr("status") == "passed")
    return {
        "events": float(len(exps)),
        "tool_calls": float(len(tool_events)),
        "tool_failure_rate": round(failures / len(tool_events), 4) if tool_events else 0.0,
        "guard_denials": float(sum(1 for e in exps if e.kind is ExperienceKind.GUARD_DENIAL)),
        "test_runs": float(len(tests)),
        "test_pass_rate": round(passed_tests / len(tests), 4) if tests else 0.0,
    }
