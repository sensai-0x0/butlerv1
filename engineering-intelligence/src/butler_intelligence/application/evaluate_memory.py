"""Use case: evaluate engineering memory on conflicts, staleness, provenance and regressions (Phase 11).

The view is built from the same functions that build agent context (authority first, then memory with
conflict notes), so a passing case means agents really see what the case expects.
"""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import replace
from pathlib import Path

from ..domain.candidate import CandidateStatus
from ..domain.evaluation import EvalCaseResult, EvalReport
from ..domain.memory_eval import MemoryEvalCase, MemoryView
from ..domain.normative import NormKind, NormSource
from ..evaluation.datasets import load_memory_dataset
from ..evaluation.memory_scoring import DEFAULT_MEMORY_THRESHOLDS, score_case, summarize
from ..retrieval.lexical import query_terms
from ..retrieval.norm_ranking import rank_norms
from . import Workspace
from .conflicts import annotate
from .retrieve_context import retrieve

MEMORY_EVAL_PREFIX = "memory:"  # stored dataset names, so memory and retrieval runs never compare


def norm_ref(norm: NormSource) -> str:
    return f"ADR-{norm.number:04d}" if norm.kind is NormKind.ADR and norm.number is not None else norm.path


def memory_view(ws: Workspace, case: MemoryEvalCase) -> MemoryView:
    scored = retrieve(ws, case.query, case.path, agent=case.agent)
    items = [s.item for s in scored]
    terms = query_terms(f"{case.query} {case.path}".strip())
    norms = rank_norms(ws.store.normative.list(), terms, case.path)
    notes = annotate(ws, items)
    provenance = {}
    for item in items:
        origin = ws.candidates.get(item.provenance.candidate_id)
        provenance[item.key] = bool(item.evidence) and origin is not None and origin.status is CandidateStatus.APPROVED
    return MemoryView(
        norms=tuple(norm_ref(s.norm) for s in norms),
        knowledge=tuple(i.key for i in items),
        notes={i.key: notes[i.id] for i in items if i.id in notes},
        provenance_ok=provenance,
    )


def evaluate_memory(
    ws: Workspace,
    dataset_path: Path,
    thresholds: Mapping[str, float] = DEFAULT_MEMORY_THRESHOLDS,
    persist: bool = True,
) -> tuple[EvalReport, list[str]]:
    cases = load_memory_dataset(dataset_path)
    results = [score_case(case, memory_view(ws, case)) for case in cases]
    name = MEMORY_EVAL_PREFIX + dataset_path.stem
    metrics, reasons = summarize(results, ws.evaluations.previous_metrics(name), thresholds)
    report = EvalReport(
        dataset=name,
        k=ws.config.top_k,
        results=tuple(
            EvalCaseResult(
                case_id=r.case_id,
                retrieved_keys=r.missing + r.shown_forbidden + r.unwarned,  # what went wrong, for the report
                recall=r.scores["required_recall"],
                precision=r.scores["forbidden_clean"],
                reciprocal_rank=1.0 if r.passed else 0.0,
            )
            for r in results
        ),
        metrics=tuple(sorted(metrics.items())),
        passed=not reasons,
    )
    report = replace(report, created_at=ws.clock())
    if persist:
        ws.evaluations.add(report)
    return report, reasons
