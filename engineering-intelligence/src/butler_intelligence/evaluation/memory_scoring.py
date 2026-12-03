"""Deterministic scoring for memory eval cases: pure functions over a MemoryView."""

from __future__ import annotations

from collections.abc import Mapping, Sequence

from ..domain.memory_eval import MemoryCaseResult, MemoryEvalCase, MemoryView
from .metrics import mean
from .runner import regressions

DIMENSIONS = ("required_recall", "forbidden_clean", "conflict_detection", "provenance_integrity")
DEFAULT_MEMORY_THRESHOLDS: Mapping[str, float] = {
    "required_recall": 0.8,
    "forbidden_clean": 1.0,  # a superseded or proposed source shown as guidance is always a failure
    "conflict_detection": 1.0,
    "provenance_integrity": 1.0,
}


def _fraction(hits: int, total: int) -> float:
    return hits / total if total else 1.0


def score_case(case: MemoryEvalCase, view: MemoryView) -> MemoryCaseResult:
    shown = set(view.shown)
    missing = tuple(ref for ref in case.required if ref not in shown)
    forbidden = tuple(ref for ref in case.forbidden if ref in shown)
    unwarned = tuple(key for key, text in case.warnings if not any(text in note for note in view.notes.get(key, ())))
    traced = sum(1 for key in view.knowledge if view.provenance_ok.get(key, False))
    scores = {
        "required_recall": _fraction(len(case.required) - len(missing), len(case.required)),
        "forbidden_clean": 0.0 if forbidden else 1.0,
        "conflict_detection": _fraction(len(case.warnings) - len(unwarned), len(case.warnings)),
        "provenance_integrity": _fraction(traced, len(view.knowledge)),
    }
    return MemoryCaseResult(case.id, case.category, scores, missing, forbidden, unwarned)


def summarize(
    results: Sequence[MemoryCaseResult],
    previous: Mapping[str, float] | None,
    thresholds: Mapping[str, float] = DEFAULT_MEMORY_THRESHOLDS,
) -> tuple[dict[str, float], list[str]]:
    """Aggregate metrics plus the reasons the run fails (empty when it passes)."""
    metrics = {name: round(mean([r.scores[name] for r in results]), 4) for name in DIMENSIONS}
    metrics["case_pass_rate"] = round(mean([1.0 if r.passed else 0.0 for r in results]), 4)
    reasons = [
        f"{name} {metrics[name]:.3f} < threshold {floor:.3f}"
        for name, floor in thresholds.items()
        if name in metrics and metrics[name] < floor
    ]
    reasons += [f"regression case {r.case_id} failed" for r in results if r.category == "regression" and not r.passed]
    reasons += regressions(metrics, previous)
    if not results:
        reasons.append("dataset is empty")
    return metrics, reasons
