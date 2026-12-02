"""Next-step predictor: given the steps so far, which step usually comes next?

An order-2 Markov model with stupid-backoff to order 1 and to the unigram prior.
It is the learned form of Butler's Gen 2 cue ("Open your usual next ...").
"""

from __future__ import annotations

from collections import Counter, defaultdict
from collections.abc import Sequence
from dataclasses import dataclass, field

BACKOFF = 0.4
END = "<end>"


@dataclass(frozen=True)
class MarkovModel:
    order2: dict[tuple[str, str], Counter[str]] = field(default_factory=dict)
    order1: dict[str, Counter[str]] = field(default_factory=dict)
    unigram: Counter[str] = field(default_factory=Counter)

    def rank(self, history: Sequence[str], k: int = 3) -> list[tuple[str, float]]:
        scores: dict[str, float] = defaultdict(float)
        weight = 1.0
        tables: list[Counter[str] | None] = []
        if len(history) >= 2:
            tables.append(self.order2.get((history[-2], history[-1])))
        if history:
            tables.append(self.order1.get(history[-1]))
        tables.append(self.unigram)
        for table in tables:
            if table:
                total = sum(table.values())
                for token, count in table.items():
                    scores[token] = max(scores[token], weight * count / total)
                if weight == 1.0:
                    break  # the most specific table with evidence wins outright
            weight *= BACKOFF
        return sorted(scores.items(), key=lambda kv: (-kv[1], kv[0]))[:k]


def train_markov(sequences: Sequence[Sequence[str]]) -> MarkovModel:
    order2: dict[tuple[str, str], Counter[str]] = defaultdict(Counter)
    order1: dict[str, Counter[str]] = defaultdict(Counter)
    unigram: Counter[str] = Counter()
    for seq in sequences:
        padded = [*seq, END]
        for i, token in enumerate(padded):
            unigram[token] += 1
            if i >= 1:
                order1[padded[i - 1]][token] += 1
            if i >= 2:
                order2[(padded[i - 2], padded[i - 1])][token] += 1
    return MarkovModel(dict(order2), dict(order1), unigram)


def evaluate_markov(model: MarkovModel, sequences: Sequence[Sequence[str]]) -> dict[str, float | int]:
    """Top-1 and top-3 accuracy predicting each step from the steps before it."""
    hits1 = hits3 = total = 0
    for seq in sequences:
        padded = [*seq, END]
        for i in range(1, len(padded)):
            ranked = [t for t, _ in model.rank(padded[:i], k=3)]
            total += 1
            hits1 += int(bool(ranked) and ranked[0] == padded[i])
            hits3 += int(padded[i] in ranked)
    return {
        "n_predictions": total,
        "top1": round(hits1 / max(1, total), 4),
        "top3": round(hits3 / max(1, total), 4),
    }


def export_markov(model: MarkovModel, *, model_id: str, trained_on: str) -> dict[str, object]:
    def norm(table: Counter[str]) -> dict[str, float]:
        total = sum(table.values())
        return {t: round(c / total, 6) for t, c in table.most_common()}

    return {
        "modelId": model_id,
        "version": 1,
        "kind": "markov_backoff",
        "trainedOn": trained_on,
        "backoff": BACKOFF,
        "end": END,
        "order2": {f"{a}|{b}": norm(t) for (a, b), t in model.order2.items()},
        "order1": {a: norm(t) for a, t in model.order1.items()},
        "unigram": norm(model.unigram),
    }
