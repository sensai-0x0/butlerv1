"""Use case: export engineering episodes as a standard OCEL 2.0 SQLite file for process mining (Phase 6)."""

from __future__ import annotations

from datetime import UTC, datetime
from pathlib import Path

from ..domain.link import LinkRelation
from ..domain.ocel import EvidenceRelation, project
from ..storage.ocel_sqlite import write_ocel
from . import Workspace

BEGINNING = datetime(1970, 1, 1, tzinfo=UTC)
EVIDENCE = (LinkRelation.EVIDENCE_FOR, LinkRelation.EVIDENCE_AGAINST)


def _target_kind(ws: Workspace, ref: str) -> str | None:
    if ws.candidates.get(ref) is not None:
        return "hypothesis"
    return "knowledge" if ws.knowledge.get(ref) is not None else None


def export_ocel(ws: Workspace, destination: Path, since: datetime | None = None) -> dict[str, int]:
    episodes = ws.experiences.between(since or BEGINNING, ws.clock())
    evidence: list[EvidenceRelation] = []
    for episode in episodes:
        for link in ws.store.links.for_ref(episode.id):
            kind = _target_kind(ws, link.target_ref) if link.source_ref == episode.id else None
            if kind and link.relation in EVIDENCE:
                evidence.append(EvidenceRelation(episode.id, kind, link.target_ref, link.relation.value))
    promotions = [
        (c.id, link.target_ref)
        for c in ws.candidates.list(None)
        for link in ws.store.links.for_ref(c.id)
        if link.relation is LinkRelation.PROMOTED_TO and link.source_ref == c.id
    ]
    log = project(episodes, evidence, ws.store.tasks.list(), promotions)
    return write_ocel(log, destination)
