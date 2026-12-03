"""Use case: evolve knowledge — propose a new version, retire, or inspect lineage."""

from __future__ import annotations

from ..domain.candidate import KnowledgeCandidate
from ..domain.evidence import Evidence
from ..domain.knowledge import KnowledgeItem
from ..governance import GovernanceError
from ..governance.approval import MIN_RATIONALE_CHARS
from ..governance.policy import is_human_reviewer
from ..governance.versioning import active_item, lineage
from . import Workspace
from .propose_knowledge import propose


def propose_supersession(
    ws: Workspace,
    key: str,
    title: str,
    body: str,
    proposed_by: str,
    source_session: str,
    evidence: tuple[Evidence, ...],
    confidence: float | None = None,
) -> KnowledgeCandidate:
    current = active_item(ws.knowledge.history(key))
    if current is None:
        raise GovernanceError(f"No active knowledge for key {key!r} to supersede")
    candidate = KnowledgeCandidate(
        key=key,
        kind=current.kind,
        title=title,
        body=body,
        proposed_by=proposed_by,
        source_session=source_session,
        evidence=evidence,
        scope=current.scope,
        confidence=current.confidence if confidence is None else confidence,
        supersedes_key=key,
        agent=current.agent,
    )
    return propose(ws, candidate)


def retire(ws: Workspace, key: str, reviewer: str, rationale: str) -> KnowledgeItem:
    if not is_human_reviewer(reviewer):
        raise GovernanceError("Only a named human reviewer may retire knowledge")
    if len(rationale.strip()) < MIN_RATIONALE_CHARS:
        raise GovernanceError("A rationale is required to retire knowledge")
    with ws.store.transaction():
        current = active_item(ws.knowledge.history(key))
        if current is None:
            raise GovernanceError(f"No active knowledge for key {key!r}")
        retired = current.retired()
        ws.knowledge.update_status(retired)
    return retired


def history(ws: Workspace, key: str) -> list[KnowledgeItem]:
    return lineage(ws.knowledge.history(key))
