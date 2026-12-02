import json
from pathlib import Path

import pytest

from butler_intelligence.application import Workspace
from butler_intelligence.application.approve_knowledge import approve
from butler_intelligence.application.evaluate_agent import evaluate_retrieval
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.domain.evaluation import EvalCase
from butler_intelligence.evaluation import metrics
from butler_intelligence.evaluation.datasets import DatasetError, load_dataset
from butler_intelligence.evaluation.runner import regressions, run
from butler_intelligence.retrieval.lexical import bm25_scores, query_terms, tokenize
from conftest import make_candidate


def write_jsonl(path: Path, rows: list[dict]) -> Path:
    path.write_text("\n".join(json.dumps(r) for r in rows) + "\n", encoding="utf-8")
    return path


def test_metrics() -> None:
    assert metrics.recall_at_k(["a", "b", "c"], ["c", "d"], 3) == 0.5
    assert metrics.recall_at_k([], [], 3) == 1.0
    assert metrics.recall_at_k(["a"], [], 3) == 0.0
    assert metrics.precision_at_k(["a", "b"], ["a"], 2) == 0.5
    assert metrics.precision_at_k([], [], 2) == 1.0
    assert metrics.precision_at_k([], ["a"], 2) == 0.0
    assert metrics.reciprocal_rank(["x", "a"], ["a"]) == 0.5
    assert metrics.reciprocal_rank(["x"], ["a"]) == 0.0
    assert metrics.reciprocal_rank([], []) == 1.0
    assert metrics.mean([]) == 0.0


def test_lexical() -> None:
    assert tokenize("The Chrome-MV3 permissions!") == ["chrome", "mv3", "permissions"]
    assert query_terms("chrome chrome perms") == ["chrome", "perms"]
    scores = bm25_scores(["chrome"], [["chrome", "rule"], ["macos"]])
    assert scores[0] > 0 and scores[1] == 0
    assert bm25_scores([], [["a"]]) == [0.0]


def test_runner_thresholds_and_regressions() -> None:
    cases = [EvalCase("c1", "q", ("a",)), EvalCase("c2", "q", ("b",))]
    report, reasons = run("ds", cases, lambda c, k: ["a"], k=3)
    assert report.metric("recall_at_k") == 0.5 and not report.passed
    assert any("recall_at_k" in r for r in reasons)
    assert regressions({"mrr": 0.5}, {"mrr": 0.9}) == ["mrr dropped 0.900 -> 0.500"]
    assert regressions({"mrr": 0.88}, {"mrr": 0.9}) == []
    _, empty_reasons = run("ds", [], lambda c, k: [], thresholds={})
    assert empty_reasons == ["dataset is empty"]


def test_dataset_validation(tmp_path: Path) -> None:
    ok = write_jsonl(tmp_path / "ok.jsonl", [{"id": "a", "query": "q", "expected": ["k"]}])
    assert load_dataset(ok)[0].expected_keys == ("k",)
    bad_rows = [
        ([{"id": "", "query": "q", "expected": []}], "'id'"),
        ([{"id": "a", "query": " ", "expected": []}], "'query'"),
        ([{"id": "a", "query": "q", "expected": "k"}], "'expected'"),
        ([{"id": "a", "query": "q", "expected": [], "path": 3}], "'path'"),
        ([{"id": "a", "query": "q", "expected": []}] * 2, "duplicate"),
        ([[1]], "object"),
    ]
    for rows, match in bad_rows:
        with pytest.raises(DatasetError, match=match):
            load_dataset(write_jsonl(tmp_path / "bad.jsonl", rows))
    (tmp_path / "broken.jsonl").write_text("{nope\n", encoding="utf-8")
    with pytest.raises(DatasetError, match="invalid JSON"):
        load_dataset(tmp_path / "broken.jsonl")


def test_evaluate_retrieval_end_to_end(ws: Workspace, tmp_path: Path) -> None:
    approve(ws, propose(ws, make_candidate()).id, "alex", "chrome rule")
    ds = write_jsonl(
        tmp_path / "retrieval.jsonl",
        [
            {
                "id": "perm",
                "query": "which chrome permissions may the extension request",
                "expected": ["rule/mv3-permissions"],
                "path": "core/chrome/",
            },
            {"id": "abstain", "query": "kubernetes helm chart", "expected": []},
        ],
    )
    report, reasons = evaluate_retrieval(ws, ds, k=3)
    assert report.passed, reasons
    assert report.metric("mrr") == 1.0
    assert ws.evaluations.previous_metrics("retrieval") == dict(report.metrics)
