"""Typed links between Supervisor records, the same idea as engineering memory's memory_links.

Links relate memory rows to each other and to the findings, reflections, evidence and proposals behind them.
The allowed (relation, source, target) pairs are enforced here and, from migration 0002, by the database.
A link's id is derived from its content, so writing the same link twice records it once (loops are idempotent).
"""

from __future__ import annotations

from enum import StrEnum

from pydantic import Field, model_validator

from butler_supervisor.domain.primitives import ID_PATTERN, StrictModel, sha256_hex


class LinkRelation(StrEnum):
    EVIDENCE_FOR = "evidence_for"
    EVIDENCE_AGAINST = "evidence_against"
    DERIVED_FROM = "derived_from"
    SUPERSEDES = "supersedes"
    PROMOTED_TO = "promoted_to"
    DUPLICATES = "duplicates"
    CONTRADICTS = "contradicts"
    PROPOSES = "proposes"
    AMENDS = "amends"


class NodeType(StrEnum):
    MEMORY = "memory"
    FINDING = "finding"
    REFLECTION = "reflection"
    EVIDENCE = "evidence"
    PROPOSAL = "proposal"
    AMENDMENT = "amendment"


R, N = LinkRelation, NodeType
_SUPPORT_SOURCES = (N.EVIDENCE, N.FINDING, N.REFLECTION)
ALLOWED_PAIRS: frozenset[tuple[LinkRelation, NodeType, NodeType]] = frozenset(
    {(R.EVIDENCE_FOR, s, N.MEMORY) for s in _SUPPORT_SOURCES}
    | {(R.EVIDENCE_AGAINST, s, N.MEMORY) for s in _SUPPORT_SOURCES}
    | {(R.DERIVED_FROM, N.MEMORY, N.FINDING), (R.DERIVED_FROM, N.MEMORY, N.REFLECTION)}
    | {(r, N.MEMORY, N.MEMORY) for r in (R.SUPERSEDES, R.PROMOTED_TO, R.DUPLICATES, R.CONTRADICTS)}
    | {(R.PROPOSES, N.PROPOSAL, N.MEMORY)}
    | {(R.AMENDS, N.AMENDMENT, N.MEMORY)}  # schema v3
)


def link_id(relation: LinkRelation, source_type: NodeType, source_id: str, target_type: NodeType,
            target_id: str) -> str:
    return "lnk-" + sha256_hex(f"{relation}|{source_type}:{source_id}|{target_type}:{target_id}")[:40]


class MemoryLink(StrictModel):
    relation: LinkRelation
    source_type: NodeType
    source_id: str = Field(pattern=ID_PATTERN)
    target_type: NodeType
    target_id: str = Field(pattern=ID_PATTERN)

    @model_validator(mode="after")
    def _allowed(self) -> MemoryLink:
        if (self.relation, self.source_type, self.target_type) not in ALLOWED_PAIRS:
            raise ValueError(f"cannot link {self.source_type} -[{self.relation}]-> {self.target_type}")
        if (self.source_type, self.source_id) == (self.target_type, self.target_id):
            raise ValueError("a record cannot link to itself")
        return self

    @property
    def link_id(self) -> str:
        return link_id(self.relation, self.source_type, self.source_id, self.target_type, self.target_id)
