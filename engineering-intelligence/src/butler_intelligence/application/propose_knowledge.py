"""Use case: submit a knowledge candidate for human review."""

from __future__ import annotations

from dataclasses import replace

from ..domain.candidate import KnowledgeCandidate
from ..governance import GovernanceError
from ..governance.policy import validate_candidate
from ..governance.versioning import active_item, content_hash
from . import Workspace
from .memory_links import link_evidence


def _fingerprint(c: KnowledgeCandidate) -> str:
    return content_hash(c.title, c.body, c.scope)


def propose(ws: Workspace, candidate: KnowledgeCandidate) -> KnowledgeCandidate:
    """Validate and persist a candidate. Identical pending proposals are deduplicated."""
    problems = validate_candidate(candidate)
    if problems:
        raise GovernanceError("Candidate rejected by policy: " + "; ".join(problems))
    existing = ws.knowledge.history(candidate.key)
    if active_item(existing) and candidate.supersedes_key != candidate.key:
        raise GovernanceError(
            f"Key {candidate.key!r} already has active knowledge; propose with supersedes_key to replace it"
        )
    if candidate.supersedes_key and candidate.supersedes_key != candidate.key:
        raise GovernanceError("supersedes_key must equal key (a new version of the same knowledge)")
    fingerprint = _fingerprint(candidate)
    for pending in ws.candidates.pending_for_key(candidate.key):
        if _fingerprint(pending) == fingerprint:
            return pending
    with ws.store.transaction():
        saved = ws.candidates.add(replace(candidate, created_at=ws.clock()))
        link_evidence(ws, saved.id, saved.evidence)
    return saved
