"""Run an eval dataset against a retrieval function and gate on thresholds and regressions."""

from __future__ import annotations

from collections.abc import Callable, Mapping, Sequence

from ..domain.evaluation import EvalCase, EvalCaseResult, EvalReport
from .metrics import mean, precision_at_k, recall_at_k, reciprocal_rank

RetrieveFn = Callable[[EvalCase, int], Sequence[str]]

DEFAULT_THRESHOLDS: Mapping[str, float] = {"recall_at_k": 0.8, "mrr": 0.6}
REGRESSION_TOLERANCE = 0.05


def evaluate_case(case: EvalCase, retrieved: Sequence[str], k: int) -> EvalCaseResult:
    return EvalCaseResult(
        case_id=case.id,
        retrieved_keys=tuple(retrieved[:k]),
        recall=recall_at_k(retrieved, case.expected_keys, k),
        precision=precision_at_k(retrieved, case.expected_keys, k),
        reciprocal_rank=reciprocal_rank(retrieved[:k], case.expected_keys),
    )


def regressions(
    current: Mapping[str, float], previous: Mapping[str, float] | None, tolerance: float = REGRESSION_TOLERANCE
) -> list[str]:
    if not previous:
        return []
    return [
        f"{name} dropped {previous[name]:.3f} -> {value:.3f}"
        for name, value in current.items()
        if name in previous and previous[name] - value > tolerance
    ]


def run(
    dataset: str,
    cases: Sequence[EvalCase],
    retrieve: RetrieveFn,
    k: int = 5,
    thresholds: Mapping[str, float] = DEFAULT_THRESHOLDS,
    previous: Mapping[str, float] | None = None,
) -> tuple[EvalReport, list[str]]:
    """Return the report plus human-readable reasons it failed (empty when passed)."""
    results = tuple(evaluate_case(c, retrieve(c, k), k) for c in cases)
    metrics = {
        "recall_at_k": round(mean([r.recall for r in results]), 4),
        "precision_at_k": round(mean([r.precision for r in results]), 4),
        "mrr": round(mean([r.reciprocal_rank for r in results]), 4),
    }
    reasons = [
        f"{name} {metrics[name]:.3f} < threshold {floor:.3f}"
        for name, floor in thresholds.items()
        if name in metrics and metrics[name] < floor
    ]
    reasons.extend(regressions(metrics, previous))
    if not cases:
        reasons.append("dataset is empty")
    report = EvalReport(
        dataset=dataset, k=k, results=results, metrics=tuple(sorted(metrics.items())), passed=not reasons
    )
    return report, reasons
