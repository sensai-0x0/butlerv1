"""Blend lexical relevance with confidence, scope fit, and recency into one explainable score."""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass
from datetime import datetime

from ..domain.knowledge import KnowledgeItem, KnowledgeKind
from ..governance.policy import MIN_RETRIEVAL_CONFIDENCE
from .lexical import bm25_scores, tokenize

WEIGHT_LEXICAL = 0.60
WEIGHT_CONFIDENCE = 0.20
WEIGHT_SCOPE = 0.15
WEIGHT_RECENCY = 0.05
RECENCY_HALF_LIFE_DAYS = 90.0
TITLE_BOOST = 2  # title tokens are repeated so they weigh more than body tokens
# With no query (e.g. session start) only standing guidance is worth surfacing.
QUERYLESS_KINDS = frozenset({KnowledgeKind.RULE, KnowledgeKind.DECISION, KnowledgeKind.PITFALL})


@dataclass(frozen=True, slots=True)
class ScoredItem:
    item: KnowledgeItem
    score: float
    lexical: float
    scope_match: bool


def _doc_tokens(item: KnowledgeItem) -> list[str]:
    return tokenize(item.title) * TITLE_BOOST + tokenize(item.body) + tokenize(" ".join(item.scope))


def _recency(item: KnowledgeItem, now: datetime) -> float:
    age_days = max(0.0, (now - item.created_at).total_seconds() / 86_400)
    return 0.5 ** (age_days / RECENCY_HALF_LIFE_DAYS)


def _eligible(item: KnowledgeItem, path: str, agent: str | None) -> bool:
    if not item.is_active or item.confidence < MIN_RETRIEVAL_CONFIDENCE:
        return False
    if item.agent is not None and item.agent != agent:
        return False  # specialist memory is retrieved only by its agent
    return not (path and item.scope and not item.applies_to(path))


def rank(
    items: Sequence[KnowledgeItem],
    query: Sequence[str],
    now: datetime,
    path: str = "",
    limit: int = 5,
    agent: str | None = None,
) -> list[ScoredItem]:
    pool = [i for i in items if _eligible(i, path, agent)]
    if not query:
        pool = [i for i in pool if i.kind in QUERYLESS_KINDS]
    raw = bm25_scores(query, [_doc_tokens(i) for i in pool])
    top = max(raw, default=0.0) or 1.0
    scored: list[ScoredItem] = []
    for item, lex in zip(pool, raw, strict=True):
        if query and lex <= 0.0:
            continue
        scope_match = bool(path and item.scope and item.applies_to(path))
        score = (
            WEIGHT_LEXICAL * (lex / top)
            + WEIGHT_CONFIDENCE * item.confidence
            + WEIGHT_SCOPE * (1.0 if scope_match else 0.0)
            + WEIGHT_RECENCY * _recency(item, now)
        )
        scored.append(ScoredItem(item=item, score=round(score, 6), lexical=lex, scope_match=scope_match))
    scored.sort(key=lambda s: (-s.score, s.item.key))
    return scored[:limit]
