"""Use case: retrieve approved knowledge relevant to a prompt or file path.

Two sources, one ranking: `retrieve` asks Postgres (CLI, evals); `context_from_snapshot` reads the
local snapshot (hooks). Both end in `retrieval.ranking.rank`, so results agree.
"""

from __future__ import annotations

from collections.abc import Sequence
from datetime import datetime

from ..config import Config
from ..domain.knowledge import KnowledgeItem
from ..retrieval.context_builder import build_context
from ..retrieval.lexical import query_terms
from ..retrieval.norm_ranking import rank_norms
from ..retrieval.ranking import ScoredItem, rank
from ..storage.snapshot import KnowledgeSnapshot
from . import Workspace


def _terms(query: str, path: str) -> list[str]:
    return query_terms(f"{query} {path}".strip())


def retrieve(
    ws: Workspace, query: str, path: str = "", limit: int | None = None, agent: str | None = None
) -> list[ScoredItem]:
    """`agent` adds that specialist's memory to the shared pool; without it only shared memory is used."""
    terms = _terms(query, path)
    items = ws.knowledge.active(ws.knowledge.search(terms) if terms else None)
    return rank(items, terms, now=ws.clock(), path=path, limit=limit or ws.config.top_k, agent=agent)


def context_for(
    ws: Workspace, query: str, path: str = "", max_chars: int | None = None, agent: str | None = None
) -> str:
    """Authority first (accepted ADRs, rules in force), then approved memory with any conflicts flagged."""
    from .conflicts import annotate

    scored = retrieve(ws, query, path, agent=agent)
    norms = rank_norms(ws.store.normative.list(), _terms(query, path), path)
    notes = annotate(ws, [s.item for s in scored])
    return build_context(scored, max_chars or ws.config.max_context_chars, norms, notes)


def rank_items(
    items: Sequence[KnowledgeItem], config: Config, query: str, now: datetime, path: str = ""
) -> list[ScoredItem]:
    return rank(items, _terms(query, path), now=now, path=path, limit=config.top_k)


def context_from_snapshot(
    snapshot: KnowledgeSnapshot,
    config: Config,
    query: str,
    now: datetime,
    path: str = "",
    max_chars: int | None = None,
) -> str:
    """Hook-side retrieval. A snapshot that failed validation yields no context (fail closed)."""
    if not snapshot.ok or snapshot.is_empty:
        return ""
    budget = config.max_context_chars if max_chars is None else max_chars
    norms = rank_norms(snapshot.norms, _terms(query, path), path)
    return build_context(rank_items(snapshot.items, config, query, now, path), budget, norms, snapshot.annotations)
