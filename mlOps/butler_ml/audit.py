"""Data audit: is there learnable signal where we expect it?

A model trained on a signal-free target still produces numbers. These checks make
the absence of signal explicit, so nobody ships a chance-level classifier by mistake.
"""

from __future__ import annotations

from collections import Counter, defaultdict

import numpy as np
from sklearn.feature_extraction import DictVectorizer
from sklearn.linear_model import LogisticRegression
from sklearn.model_selection import StratifiedKFold, permutation_test_score

from .data import Dataset
from .next_step import evaluate_markov, train_markov
from .sequences import stable_rank

SEED = 7
PERMUTATIONS = 50
SIGNAL_P_VALUE = 0.05


def activity_from_events(dataset: Dataset) -> dict[str, object]:
    """Can an activity's type be predicted from the mix of events inside it?"""
    features: dict[str, Counter[str]] = defaultdict(Counter)
    for event in dataset.events:
        bag = features[event.context.activity_id]
        bag[f"src:{event.source.integration}"] += 1
        bag[f"evt:{event.event_type}"] += 1
    labels = {a.activity_id: a.activity_type for a in dataset.activities}
    ids = sorted(i for i in features if i in labels)
    x = DictVectorizer(sparse=False).fit_transform([_normalise(features[i]) for i in ids])
    y = np.array([labels[i] for i in ids])
    cv = StratifiedKFold(n_splits=5, shuffle=True, random_state=SEED)
    score, _, p_value = permutation_test_score(
        LogisticRegression(max_iter=2000), x, y, cv=cv, n_permutations=PERMUTATIONS, random_state=SEED
    )
    majority = Counter(y).most_common(1)[0][1] / len(y)
    return {
        "n": len(ids),
        "cv_accuracy": round(float(score), 4),
        "majority_baseline": round(majority, 4),
        "permutation_p_value": round(float(p_value), 4),
        "has_signal": bool(p_value < SIGNAL_P_VALUE),
    }


def _normalise(bag: Counter[str]) -> dict[str, float]:
    total = sum(bag.values()) or 1
    return {k: v / total for k, v in bag.items()}


def next_integration_from_events(dataset: Dataset) -> dict[str, object]:
    """Does the tool someone uses next depend on the tool they used last?"""
    sessions: dict[str, list[tuple[str, str]]] = defaultdict(list)
    for event in dataset.events:
        sessions[event.context.session_id].append((event.occurred_at, event.source.integration))
    train, test = [], []
    for session_id, items in sessions.items():
        seq = [tool for _, tool in sorted(items)]
        (train if int(stable_rank(session_id)[:8], 16) % 5 else test).append(seq)
    model = train_markov(train)
    metrics = evaluate_markov(model, test)
    n_tools = len({tool for seq in train for tool in seq})
    chance = round(1 / max(1, n_tools), 4)
    return {
        **metrics,
        "chance_top1": chance,
        "has_signal": bool(metrics["top1"] > chance * 1.5),
    }


def ground_truth_consistency(dataset: Dataset) -> dict[str, object]:
    """Do labelled supporting executions belong to the labelled user and workflow?"""
    executions = {e.execution_id: e for e in dataset.executions}
    total = matched = missing = 0
    for label in dataset.labels:
        for execution_id in label.supporting_execution_ids:
            total += 1
            execution = executions.get(execution_id)
            if execution is None:
                missing += 1
            elif execution.user_id == label.user_id and execution.workflow_id == label.workflow_id:
                matched += 1
    rate = matched / max(1, total)
    return {
        "supporting_references": total,
        "consistent": matched,
        "missing": missing,
        "consistency_rate": round(rate, 4),
        "usable_for_evaluation": rate >= 0.95,
    }


def run_audit(dataset: Dataset) -> dict[str, object]:
    return {
        "activity_from_events": activity_from_events(dataset),
        "next_integration_from_events": next_integration_from_events(dataset),
        "ground_truth_consistency": ground_truth_consistency(dataset),
    }
