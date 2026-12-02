"""Workflow recognizer: names the workflow a run of steps belongs to.

Multinomial naive Bayes over unigram + bigram counts. Chosen because it is tiny,
exportable as a JSON table, trivially re-implementable in TypeScript and Swift, and
well calibrated enough to gate a quiet cue behind a confidence threshold.
"""

from __future__ import annotations

from collections import Counter, defaultdict
from collections.abc import Sequence
from dataclasses import dataclass

import numpy as np
from sklearn.feature_extraction import DictVectorizer
from sklearn.metrics import accuracy_score, f1_score
from sklearn.naive_bayes import MultinomialNB

from .sequences import OTHER_CLASS, LabelledSequence, featurize

ALPHAS = (0.05, 0.1, 0.3, 0.5, 1.0)
TARGET_PRECISION = 0.9
THRESHOLD_GRID = tuple(round(x, 2) for x in np.arange(0.30, 0.96, 0.05))


@dataclass(frozen=True)
class TrainedRecognizer:
    vectorizer: DictVectorizer
    model: MultinomialNB
    alpha: float
    threshold: float

    @property
    def classes(self) -> list[str]:
        return [str(c) for c in self.model.classes_]

    def predict_proba(self, sequences: Sequence[Sequence[str]]) -> np.ndarray:
        x = self.vectorizer.transform([featurize(s) for s in sequences])
        return self.model.predict_proba(x)


def _fit(train: Sequence[LabelledSequence], alpha: float) -> tuple[DictVectorizer, MultinomialNB]:
    vectorizer = DictVectorizer(sparse=True)
    x = vectorizer.fit_transform([featurize(s.tokens) for s in train])
    model = MultinomialNB(alpha=alpha).fit(x, [s.label for s in train])
    return vectorizer, model


def _named_precision(labels: Sequence[str], predicted: Sequence[str]) -> tuple[float, float]:
    """Precision and coverage over runs Butler would actually name (not `other`)."""
    named = [(y, p) for y, p in zip(labels, predicted) if p != OTHER_CLASS]
    real = sum(1 for y in labels if y != OTHER_CLASS)
    if not named:
        return 1.0, 0.0
    correct = sum(1 for y, p in named if y == p)
    return correct / len(named), correct / max(1, real)


def gated_predictions(proba: np.ndarray, classes: Sequence[str], threshold: float) -> list[str]:
    best = proba.argmax(axis=1)
    return [classes[i] if proba[r, i] >= threshold else OTHER_CLASS for r, i in enumerate(best)]


def train_recognizer(train: Sequence[LabelledSequence], val: Sequence[LabelledSequence]) -> TrainedRecognizer:
    """Tunes alpha by validation macro-F1, then the lowest threshold that meets target precision."""
    best: tuple[float, float, DictVectorizer, MultinomialNB] | None = None
    for alpha in ALPHAS:
        vectorizer, model = _fit(train, alpha)
        pred = model.predict(vectorizer.transform([featurize(s.tokens) for s in val]))
        score = f1_score([s.label for s in val], pred, average="macro")
        if best is None or score > best[0]:
            best = (score, alpha, vectorizer, model)
    assert best is not None
    _, alpha, vectorizer, model = best
    proba = model.predict_proba(vectorizer.transform([featurize(s.tokens) for s in val]))
    classes = [str(c) for c in model.classes_]
    labels = [s.label for s in val]
    threshold = THRESHOLD_GRID[-1]
    for candidate in THRESHOLD_GRID:
        precision, _ = _named_precision(labels, gated_predictions(proba, classes, candidate))
        if precision >= TARGET_PRECISION:
            threshold = candidate
            break
    return TrainedRecognizer(vectorizer, model, alpha, threshold)


def evaluate(recognizer: TrainedRecognizer, test: Sequence[LabelledSequence]) -> dict[str, object]:
    labels = [s.label for s in test]
    proba = recognizer.predict_proba([s.tokens for s in test])
    raw = [recognizer.classes[i] for i in proba.argmax(axis=1)]
    gated = gated_predictions(proba, recognizer.classes, recognizer.threshold)
    precision, coverage = _named_precision(labels, gated)
    by_length: dict[int, list[bool]] = defaultdict(list)
    for s, p in zip(test, raw):
        by_length[min(len(s.tokens), 6)].append(s.label == p)
    return {
        "n_test": len(test),
        "class_counts": dict(Counter(labels)),
        "accuracy": round(float(accuracy_score(labels, raw)), 4),
        "macro_f1": round(float(f1_score(labels, raw, average="macro")), 4),
        "gated_named_precision": round(precision, 4),
        "gated_coverage": round(coverage, 4),
        "accuracy_by_run_length": {
            f"{k}{'+' if k == 6 else ''}": round(sum(v) / len(v), 4) for k, v in sorted(by_length.items())
        },
        "alpha": recognizer.alpha,
        "threshold": recognizer.threshold,
    }


def export(recognizer: TrainedRecognizer, names: dict[str, str], *, model_id: str, trained_on: str) -> dict[str, object]:
    """Portable JSON: log priors plus per-class log likelihood for each feature."""
    features = list(recognizer.vectorizer.get_feature_names_out())
    log_prob = recognizer.model.feature_log_prob_
    return {
        "modelId": model_id,
        "version": 1,
        "kind": "multinomial_nb",
        "trainedOn": trained_on,
        "otherClass": OTHER_CLASS,
        "threshold": recognizer.threshold,
        "classes": [
            {
                "id": cls,
                "name": names.get(cls, "Other"),
                "logPrior": round(float(recognizer.model.class_log_prior_[i]), 6),
                "logLikelihood": {f: round(float(log_prob[i, j]), 6) for j, f in enumerate(features)},
            }
            for i, cls in enumerate(recognizer.classes)
        ],
    }
