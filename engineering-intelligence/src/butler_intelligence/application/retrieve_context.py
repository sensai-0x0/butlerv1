"""Use case: retrieve approved knowledge relevant to a prompt or file path."""

from __future__ import annotations

from ..retrieval.context_builder import build_context
from ..retrieval.lexical import query_terms
from ..retrieval.ranking import ScoredItem, rank
from ..storage import search
from . import Workspace


def retrieve(ws: Workspace, query: str, path: str = "", limit: int | None = None) -> list[ScoredItem]:
    terms = query_terms(f"{query} {path}".strip())
    ids = search.candidate_ids(ws.db, terms) if terms else None
    items = ws.knowledge.active(ids)
    return rank(items, terms, now=ws.clock(), path=path, limit=limit or ws.config.top_k)


def context_for(ws: Workspace, query: str, path: str = "", max_chars: int | None = None) -> str:
    scored = retrieve(ws, query, path)
    return build_context(scored, max_chars or ws.config.max_context_chars)
