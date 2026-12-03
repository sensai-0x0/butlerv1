"""Policy constants and validators. Pure functions; no I/O."""

from __future__ import annotations

import re

from ..domain.candidate import KnowledgeCandidate
from ..domain.knowledge import KnowledgeKind
from ..ingestion.redaction import contains_secret

KEY_RE = re.compile(r"^[a-z0-9][a-z0-9./-]{2,79}$")
MAX_TITLE_CHARS = 120
MIN_BODY_CHARS = 20
MAX_BODY_CHARS = 2_000
MAX_SCOPE_ENTRIES = 10
MIN_EVIDENCE = 1
MIN_RETRIEVAL_CONFIDENCE = 0.3
AGENT_RE = re.compile(r"^[a-z0-9][a-z0-9-]{1,39}$")
SHARED_ONLY_KINDS = frozenset({KnowledgeKind.RULE, KnowledgeKind.DECISION})
EXPERIENCE_RETENTION_DAYS = 30
AGENT_IDENTITY_PREFIXES = ("agent:", "subagent:", "claude", "hook:")


def is_agent_identity(identity: str) -> bool:
    lowered = identity.strip().lower()
    return any(lowered.startswith(prefix) for prefix in AGENT_IDENTITY_PREFIXES)


def is_human_reviewer(reviewer: str) -> bool:
    return bool(reviewer.strip()) and not is_agent_identity(reviewer)


def validate_scope(scope: tuple[str, ...]) -> list[str]:
    errors: list[str] = []
    if len(scope) > MAX_SCOPE_ENTRIES:
        errors.append(f"scope may list at most {MAX_SCOPE_ENTRIES} path prefixes")
    for entry in scope:
        if entry.startswith("/") or ".." in entry.split("/"):
            errors.append(f"scope entry must be repo-relative without traversal: {entry!r}")
    return errors


def validate_candidate(candidate: KnowledgeCandidate) -> list[str]:
    """Return a list of human-readable policy violations (empty when valid)."""
    errors: list[str] = []
    if not KEY_RE.match(candidate.key):
        errors.append("key must be 3-80 chars of lowercase letters, digits, '.', '/', or '-'")
    if not candidate.title.strip() or len(candidate.title) > MAX_TITLE_CHARS:
        errors.append(f"title is required and must be <= {MAX_TITLE_CHARS} chars")
    if not MIN_BODY_CHARS <= len(candidate.body.strip()) <= MAX_BODY_CHARS:
        errors.append(f"body must be {MIN_BODY_CHARS}-{MAX_BODY_CHARS} chars")
    if len(candidate.evidence) < MIN_EVIDENCE:
        errors.append("at least one piece of evidence is required")
    if not 0.0 <= candidate.confidence <= 1.0:
        errors.append("confidence must be within [0, 1]")
    if not candidate.proposed_by.strip():
        errors.append("proposed_by is required")
    if contains_secret(" ".join((candidate.title, candidate.body))):
        errors.append("candidate text appears to contain a secret; redact it before proposing")
    errors.extend(validate_scope(candidate.scope))
    if candidate.agent is not None:
        if not AGENT_RE.match(candidate.agent):
            errors.append("agent must be a lowercase specialist name such as macos-engineer")
        if candidate.kind in SHARED_ONLY_KINDS:
            errors.append(
                "rule and decision knowledge must be shared, never agent-only: "
                "a constraint needs one home every agent reads"
            )
    return errors
