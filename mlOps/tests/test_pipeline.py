from __future__ import annotations

import json
import math
from pathlib import Path

import pytest

from butler_ml.audit import ground_truth_consistency
from butler_ml.data import DataError, Dataset, Execution, ExecutionStep, GroundTruthLabel, _read_jsonl
from butler_ml.next_step import END, evaluate_markov, train_markov
from butler_ml.recognizer import export, gated_predictions, train_recognizer
from butler_ml.sequences import (
    OTHER_CLASS,
    LabelledSequence,
    browser_projection,
    collapse_repeats,
    featurize,
    prefixes,
    stratified_split,
)


def _execution(eid: str, wf: str, user: str = "u1") -> Execution:
    return Execution(
        execution_id=eid,
        workflow_id=wf,
        user_id=user,
        status="succeeded",
        started_at="2026-11-01T00:00:00+00:00",
        steps=(ExecutionStep(step_id="s1", status="succeeded", action_id=None),),
    )


def test_collapse_and_projection_match_extension_trail() -> None:
    assert collapse_repeats(["a", "a", "b", "a"]) == ("a", "b", "a")
    assert browser_projection(["linear", "vscode", "github", "github", "claude"]) == ("linear", "github", "claude")


def test_featurize_counts_unigrams_and_bigrams() -> None:
    assert featurize(["linear", "github", "linear"]) == {
        "u:linear": 2,
        "u:github": 1,
        "b:linear>github": 1,
        "b:github>linear": 1,
    }


def test_split_is_deterministic_disjoint_and_stratified() -> None:
    executions = [_execution(f"e{i}", f"wf_{i % 3}") for i in range(60)]
    first, second = stratified_split(executions), stratified_split(list(reversed(executions)))
    assert first == second
    for wf in ("wf_0", "wf_1", "wf_2"):
        splits = {first[e.execution_id] for e in executions if e.workflow_id == wf}
        assert splits == {"train", "val", "test"}


def test_prefixes_never_cross_splits() -> None:
    seq = LabelledSequence("e1", "wf", ("a", "b", "c", "d"), "test")
    out = prefixes(seq)
    assert [p.tokens for p in out] == [("a", "b"), ("a", "b", "c"), ("a", "b", "c", "d")]
    assert {p.split for p in out} == {"test"}


def test_markov_prefers_specific_context_and_backs_off() -> None:
    model = train_markov([["a", "b", "c"], ["a", "b", "c"], ["x", "b", "d"]])
    assert model.rank(["a", "b"], k=1)[0][0] == "c"
    assert model.rank(["x", "b"], k=1)[0][0] == "d"
    assert model.rank(["unseen"], k=1)[0][0] in {"a", "b", "c", "d", "x", END}
    assert evaluate_markov(model, [["a", "b", "c"]])["top1"] == 1.0


def _score_exported(model: dict, sites: list[str]) -> tuple[str, float]:
    """Reference scorer that mirrors src/core/workflowModel.ts line for line."""
    feats = featurize(sites)
    scores = []
    for cls in model["classes"]:
        s = cls["logPrior"]
        for name, count in feats.items():
            if name in cls["logLikelihood"]:
                s += count * cls["logLikelihood"][name]
        scores.append(s)
    top = max(scores)
    total = sum(math.exp(s - top) for s in scores)
    best = scores.index(top)
    return model["classes"][best]["id"], 1 / total


def _toy_sequences() -> list[LabelledSequence]:
    review = [LabelledSequence(f"r{i}", "wf_review", ("github", "claude", "github"), "train") for i in range(6)]
    triage = [LabelledSequence(f"t{i}", "wf_triage", ("linear", "claude", "linear"), "train") for i in range(6)]
    other = [LabelledSequence(f"o{i}", OTHER_CLASS, ("notion", "chatgpt"), "train") for i in range(6)]
    return review + triage + other


def test_exported_table_reproduces_sklearn_probabilities() -> None:
    data = _toy_sequences()
    recognizer = train_recognizer(data, data)
    exported = export(recognizer, {"wf_review": "Review"}, model_id="t", trained_on="toy")
    for sites in (["github", "claude"], ["linear", "claude", "linear"], ["notion", "chatgpt"]):
        proba = recognizer.predict_proba([sites])[0]
        cls, conf = _score_exported(exported, sites)
        assert cls == recognizer.classes[int(proba.argmax())]
        assert conf == pytest.approx(float(proba.max()), abs=1e-4)
    assert json.loads(json.dumps(exported))["classes"][0]["name"]


def test_gate_falls_back_to_other_below_threshold() -> None:
    import numpy as np

    proba = np.array([[0.6, 0.4], [0.95, 0.05]])
    assert gated_predictions(proba, ["wf_a", "wf_b"], 0.9) == [OTHER_CLASS, "wf_a"]


def test_loader_rejects_malformed_rows(tmp_path: Path) -> None:
    bad = tmp_path / "rows.jsonl"
    bad.write_text('{"execution_id": "e1"}\n', encoding="utf-8")
    with pytest.raises(DataError, match="rows.jsonl:1"):
        _read_jsonl(bad, Execution)


def test_ground_truth_consistency_flags_mismatched_references() -> None:
    dataset = Dataset(
        actions=(),
        executions=(_execution("e1", "wf_a", "u1"), _execution("e2", "wf_b", "u2")),
        workflows=(),
        events=(),
        activities=(),
        labels=(
            GroundTruthLabel(
                label_id="g1", user_id="u1", workflow_id="wf_a", supporting_execution_ids=("e1", "e2", "nope"), split="test"
            ),
        ),
    )
    result = ground_truth_consistency(dataset)
    assert (result["consistent"], result["missing"], result["usable_for_evaluation"]) == (1, 1, False)
