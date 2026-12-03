"""Rank normative sources (accepted ADRs, rules in force) for a query (knowledge-architecture.md §3).

Accepted decisions sit at the top of the authority hierarchy, so the context lists them first, as
pointers to the authoritative file. Proposed, rejected, superseded, deprecated and removed sources are
never presented as current guidance. Rule path scopes are honoured.
"""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import dataclass
from fnmatch import fnmatch

from ..domain.normative import NormKind, NormSource, NormStatus
from .lexical import bm25_scores, tokenize

AUTHORITATIVE = frozenset({NormStatus.ACCEPTED, NormStatus.IN_FORCE})
MAX_NORMS = 3


@dataclass(frozen=True, slots=True)
class ScoredNorm:
    norm: NormSource
    score: float


def _applies(norm: NormSource, path: str) -> bool:
    return not path or not norm.scope or any(fnmatch(path, pattern) for pattern in norm.scope)


def _tokens(norm: NormSource) -> list[str]:
    label = "adr decision" if norm.kind is NormKind.ADR else "rule"
    return tokenize(norm.title) * 2 + tokenize(" ".join(norm.scope)) + tokenize(label)


def rank_norms(
    norms: Sequence[NormSource], query: Sequence[str], path: str = "", limit: int = MAX_NORMS
) -> list[ScoredNorm]:
    """Authoritative sources that match the query terms, best first. Nothing without a query."""
    if not query:
        return []
    pool = [n for n in norms if n.status in AUTHORITATIVE and _applies(n, path)]
    scores = bm25_scores(query, [_tokens(n) for n in pool])
    ranked = [ScoredNorm(n, round(s, 6)) for n, s in zip(pool, scores, strict=True) if s > 0]
    ranked.sort(key=lambda s: (-s.score, s.norm.kind.value, s.norm.number or 0, s.norm.id))
    return ranked[:limit]
