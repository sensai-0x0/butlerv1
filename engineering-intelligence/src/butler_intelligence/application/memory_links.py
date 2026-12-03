"""Record how memories relate as they move between types (evidence, promotion, supersession, derivation).

Links are written next to the change that creates the relationship, inside the same transaction. A
referenced record that no longer exists (an expired episode) is skipped: the evidence pointer kept on
the record itself still names it.
"""

from __future__ import annotations

from collections.abc import Iterable

from ..domain.evidence import Evidence, EvidenceKind
from ..domain.knowledge import KnowledgeItem
from ..domain.link import LinkRelation, MemoryLink
from . import Workspace


def link(ws: Workspace, source_ref: str, target_ref: str, relation: LinkRelation) -> bool:
    return ws.store.links.add(MemoryLink(source_ref, target_ref, relation, created_at=ws.clock()))


def link_evidence(ws: Workspace, target_ref: str, evidence: Iterable[Evidence]) -> int:
    """`evidence_for` links from every experience the evidence names to `target_ref`."""
    return sum(
        link(ws, e.ref, target_ref, LinkRelation.EVIDENCE_FOR) for e in evidence if e.kind is EvidenceKind.EXPERIENCE
    )


def link_knowledge_provenance(ws: Workspace, item: KnowledgeItem) -> None:
    """A knowledge version is linked to the hypothesis it came from, its evidence and the version it replaced."""
    link(ws, item.provenance.candidate_id, item.id, LinkRelation.PROMOTED_TO)
    link_evidence(ws, item.id, item.evidence)
    if item.supersedes:
        link(ws, item.id, item.supersedes, LinkRelation.SUPERSEDES)


def link_derived(ws: Workspace, sources: Iterable[str], target_ref: str) -> None:
    """Each proposed hypothesis is `derived_from` the reflection or review that proposed it."""
    for source in sources:
        link(ws, source, target_ref, LinkRelation.DERIVED_FROM)
