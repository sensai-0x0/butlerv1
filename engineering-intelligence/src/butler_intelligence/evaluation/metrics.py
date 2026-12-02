"""Information-retrieval metrics. Cases with no expected keys measure abstention."""

from __future__ import annotations

from collections.abc import Sequence


def recall_at_k(retrieved: Sequence[str], expected: Sequence[str], k: int) -> float:
    if not expected:
        return 1.0 if not retrieved[:k] else 0.0
    hits = len(set(retrieved[:k]) & set(expected))
    return hits / len(set(expected))


def precision_at_k(retrieved: Sequence[str], expected: Sequence[str], k: int) -> float:
    top = list(retrieved[:k])
    if not top:
        return 1.0 if not expected else 0.0
    return len(set(top) & set(expected)) / len(top)


def reciprocal_rank(retrieved: Sequence[str], expected: Sequence[str]) -> float:
    if not expected:
        return 1.0 if not retrieved else 0.0
    wanted = set(expected)
    for index, key in enumerate(retrieved, start=1):
        if key in wanted:
            return 1.0 / index
    return 0.0


def mean(values: Sequence[float]) -> float:
    return sum(values) / len(values) if values else 0.0
