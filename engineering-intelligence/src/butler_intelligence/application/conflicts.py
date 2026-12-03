"""Find conflicts around approved knowledge, deterministically (knowledge-architecture.md §4).

Conflicts are surfaced next to the knowledge, never resolved silently:
- contested: records are linked to it as evidence against;
- under review: an undecided hypothesis proposes a revised version of the same key;
- stale source: its evidence cites an ADR that is now superseded, deprecated, rejected or removed.
"""

from __future__ import annotations

from collections.abc import Sequence

from ..domain.evidence import EvidenceKind
from ..domain.knowledge import KnowledgeItem
from ..domain.link import LinkRelation
from ..domain.normative import NormKind, NormStatus
from . import Workspace

STALE_NORMS = frozenset({NormStatus.SUPERSEDED, NormStatus.DEPRECATED, NormStatus.REJECTED, NormStatus.REMOVED})


def annotate(ws: Workspace, items: Sequence[KnowledgeItem]) -> dict[str, tuple[str, ...]]:
    """Warnings per knowledge id; items without a conflict are absent."""
    under_review: dict[str, list[str]] = {}
    for candidate in ws.candidates.list():
        if candidate.supersedes_key:
            under_review.setdefault(candidate.supersedes_key, []).append(candidate.id)
    adrs = {n.path: n for n in ws.store.normative.list() if n.kind is NormKind.ADR}
    notes: dict[str, tuple[str, ...]] = {}
    for item in items:
        found: list[str] = []
        against = [
            x
            for x in ws.store.links.for_ref(item.id)
            if x.relation is LinkRelation.EVIDENCE_AGAINST and x.target_ref == item.id
        ]
        if against:
            noun = "record argues" if len(against) == 1 else "records argue"
            found.append(f"contested: {len(against)} {noun} against it — investigate before relying on it")
        found.extend(f"a revised version ({cid}) is under review" for cid in under_review.get(item.key, ()))
        for evidence in item.evidence:
            norm = adrs.get(evidence.ref) if evidence.kind is EvidenceKind.DOC else None
            if norm is not None and norm.status in STALE_NORMS:
                found.append(f"cites ADR-{norm.number:04d}, which is {norm.status.value}")
        if found:
            notes[item.id] = tuple(found)
    return notes
