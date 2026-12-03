"""Use case: investigate a hypothesis (butlers-memory.md, type 5). Open to agents; deciding is not.

Agents may start an investigation with a verification method, record results, attach evidence for or
against, and mark the hypothesis supported or refuted. Promotion (approve) and rejection stay with a
named person (`approve_knowledge`). Every step is recorded as an append-only note.
"""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import replace

from ..domain.candidate import MAX_VERIFICATION_CHARS, CandidateStatus, KnowledgeCandidate
from ..domain.hypothesis import MAX_NOTE_CHARS, HypothesisNote, NoteKind, can_transition
from ..domain.link import LinkRelation
from ..governance import GovernanceError
from ..ingestion.redaction import contains_secret, redact
from . import Workspace
from .memory_links import link


def _clean(text: str, limit: int, label: str) -> str:
    collapsed = " ".join(text.split())
    if not collapsed:
        raise GovernanceError(f"a {label} is required")
    if len(collapsed) > limit:
        raise GovernanceError(f"{label} exceeds {limit} chars")
    if contains_secret(collapsed):
        raise GovernanceError(f"{label} appears to contain a secret")
    return redact(collapsed, max_chars=limit)


def _load(ws: Workspace, hypothesis_id: str) -> KnowledgeCandidate:
    candidate = ws.candidates.get(hypothesis_id)
    if candidate is None:
        raise GovernanceError(f"unknown hypothesis {hypothesis_id}")
    if not candidate.is_pending:
        raise GovernanceError(f"Candidate {candidate.id} is already {candidate.status.value}")
    return candidate


def _note(ws: Workspace, hypothesis_id: str, kind: NoteKind, text: str, by: str, **status: object) -> None:
    ws.store.hypothesis_notes.add(
        HypothesisNote(hypothesis_id, kind, text, by.strip() or "agent:unknown", recorded_at=ws.clock(), **status)
    )


def _move(ws: Workspace, candidate: KnowledgeCandidate, target: CandidateStatus, by: str, text: str):
    if not can_transition(candidate.status, target):
        raise GovernanceError(f"Candidate {candidate.id} cannot move from {candidate.status.value} to {target.value}")
    updated = candidate.with_status(target)
    ws.candidates.set_status(updated)
    _note(ws, candidate.id, NoteKind.STATUS, text, by, status_from=candidate.status, status_to=target)
    return updated


def investigate(ws: Workspace, hypothesis_id: str, by: str, verification_method: str) -> KnowledgeCandidate:
    method = _clean(verification_method, MAX_VERIFICATION_CHARS, "verification method")
    with ws.store.transaction():
        updated = _move(ws, _load(ws, hypothesis_id), CandidateStatus.INVESTIGATING, by, f"Investigating: {method}")
        updated = replace(updated, verification_method=method)
        ws.candidates.set_verification(updated)
    return updated


def _conclude(
    ws: Workspace, hypothesis_id: str, by: str, reason: str, evidence: Sequence[str], against: bool
) -> KnowledgeCandidate:
    text = _clean(reason, MAX_NOTE_CHARS, "reason")
    relation = LinkRelation.EVIDENCE_AGAINST if against else LinkRelation.EVIDENCE_FOR
    target = CandidateStatus.REFUTED if against else CandidateStatus.SUPPORTED
    with ws.store.transaction():
        candidate = _load(ws, hypothesis_id)
        for ref in evidence:
            link(ws, ref, candidate.id, relation)
        return _move(ws, candidate, target, by, text)


def support(
    ws: Workspace, hypothesis_id: str, by: str, reason: str, evidence: Sequence[str] = ()
) -> KnowledgeCandidate:
    return _conclude(ws, hypothesis_id, by, reason, evidence, against=False)


def refute(ws: Workspace, hypothesis_id: str, by: str, reason: str, evidence: Sequence[str] = ()) -> KnowledgeCandidate:
    return _conclude(ws, hypothesis_id, by, reason, evidence, against=True)


def record_result(ws: Workspace, hypothesis_id: str, by: str, result: str) -> None:
    """An experiment or evaluation outcome, kept with the hypothesis whatever it shows."""
    text = _clean(result, MAX_NOTE_CHARS, "note")
    with ws.store.transaction():
        _note(ws, _load(ws, hypothesis_id).id, NoteKind.RESULT, text, by)


def add_evidence(ws: Workspace, hypothesis_id: str, ref: str, against: bool, by: str = "agent:cli") -> bool:
    """Attach an existing record as evidence for or against. False when `ref` is not a known record."""
    relation = LinkRelation.EVIDENCE_AGAINST if against else LinkRelation.EVIDENCE_FOR
    with ws.store.transaction():
        candidate = _load(ws, hypothesis_id)
        added = link(ws, ref, candidate.id, relation)
        if added:
            _note(ws, candidate.id, NoteKind.EVIDENCE, f"{ref} attached as {relation.value}", by)
    return added
