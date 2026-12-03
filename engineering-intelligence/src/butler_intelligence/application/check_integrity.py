"""Use case: deterministic memory integrity checks (engineering-memory guide §7, Phase 9).

`file_findings` needs only the repository (stdlib; usable by hooks and the verify gate).
`db_findings` checks the store too. Findings never repeat secret text.
"""

from __future__ import annotations

import re
from collections import defaultdict
from dataclasses import dataclass
from pathlib import Path

from ..domain.candidate import CandidateStatus
from ..domain.evidence import EvidenceKind
from ..domain.knowledge import KnowledgeKind
from ..domain.normative import NormKind, NormStatus
from ..ingestion.redaction import contains_secret
from ..storage.snapshot import load_snapshot
from . import Workspace
from .normative_sync import discover

ADR_REF_RE = re.compile(r"\bADR-(\d{4})\b")
REFERENCE_FILES = ("AGENTS.md", "CLAUDE.md")
REFERENCE_GLOBS = (
    "docs/engineering-intelligence/adr/*.md",
    ".claude/rules/*.md",
    ".agents/rules/*.md",
    ".agents/memory/*.md",
    "docs/engineering-intelligence/*.md",
    "docs/engineering-intelligence/memory-hierarchy/*.md",
    "core/**/AGENTS.md",
)
IGNORED = frozenset(
    {
        "docs/engineering-intelligence/adr/template.md",
        "docs/engineering-intelligence/memory-hierarchy/engineering-memory.md",
    }
)
SECRET_SCAN_EPISODES = 2_000


@dataclass(frozen=True, slots=True)
class Finding:
    severity: str  # "error" | "warning"
    code: str
    message: str
    ref: str = ""


def _reference_files(root: Path) -> list[Path]:
    paths = {root / name for name in REFERENCE_FILES if (root / name).is_file()}
    for pattern in REFERENCE_GLOBS:
        paths.update(p for p in root.glob(pattern) if p.is_file())
    return sorted(p for p in paths if p.relative_to(root).as_posix() not in IGNORED)


def file_findings(root: Path) -> list[Finding]:
    """Duplicate ADR numbers and references to ADRs that do not exist."""
    sources, warnings = discover(root)
    findings = [Finding("error", "duplicate-adr-number", w) for w in warnings if "is used by" in w]
    findings += [Finding("error", "unparseable-adr", w) for w in warnings if "is used by" not in w]
    known = {s.number for s in sources if s.kind is NormKind.ADR}
    for path in _reference_files(root):
        rel = path.relative_to(root).as_posix()
        for number in sorted({int(n) for n in ADR_REF_RE.findall(path.read_text(encoding="utf-8"))} - known):
            findings.append(Finding("error", "broken-adr-reference", f"{rel}: ADR-{number:04d} does not exist", rel))
    return findings


def _knowledge_findings(ws: Workspace) -> list[Finding]:
    findings: list[Finding] = []
    adrs = {n.path: n for n in ws.store.normative.list() if n.kind is NormKind.ADR}
    by_hash: dict[str, list[str]] = defaultdict(list)
    for item in ws.knowledge.active():
        by_hash[item.provenance.content_hash].append(item.key)
        cited = [adrs[e.ref] for e in item.evidence if e.kind is EvidenceKind.DOC and e.ref in adrs]
        for norm in cited:
            if norm.status not in (NormStatus.ACCEPTED, NormStatus.PROPOSED):
                findings.append(
                    Finding(
                        "error",
                        "superseded-decision-cited",
                        f"{item.key} rests on ADR-{norm.number:04d}, which is {norm.status.value}",
                        item.id,
                    )
                )
        if item.kind is KnowledgeKind.DECISION and not any(n.status is NormStatus.ACCEPTED for n in cited):
            findings.append(
                Finding(
                    "warning",
                    "decision-without-adr",
                    f"{item.key} is a decision with no accepted ADR behind it",
                    item.id,
                )
            )
        origin = ws.candidates.get(item.provenance.candidate_id)
        if origin is None:
            findings.append(
                Finding(
                    "warning",
                    "provenance-missing",
                    f"{item.key}: its hypothesis is not in the store (imported?)",
                    item.id,
                )
            )
        elif origin.status is not CandidateStatus.APPROVED:
            findings.append(
                Finding(
                    "error",
                    "unapproved-promotion",
                    f"{item.key} came from a hypothesis that is {origin.status.value}",
                    item.id,
                )
            )
    for keys in by_hash.values():
        if len(keys) > 1:
            findings.append(
                Finding("warning", "near-duplicate", f"identical knowledge under {', '.join(sorted(keys))}")
            )
    return findings


def _secret_findings(ws: Workspace) -> list[Finding]:
    texts: list[tuple[str, str]] = [(k.id, f"{k.title} {k.body}") for k in ws.knowledge.active()]
    texts += [(c.id, f"{c.title} {c.body}") for c in ws.candidates.list(None)]
    texts += [(e.id, e.summary) for e in ws.experiences.recent(SECRET_SCAN_EPISODES)]
    texts += [(t.id, f"{t.title} {t.checkpoint}") for t in ws.store.tasks.list()]
    return [
        Finding("error", "secret-in-memory", "secret-shaped text in a memory record", ref)
        for ref, text in texts
        if contains_secret(text)
    ]


def _register_findings(ws: Workspace, root: Path) -> list[Finding]:
    sources, _ = discover(root)
    stored = {n.id: (n.content_hash, n.status) for n in ws.store.normative.list() if n.status is not NormStatus.REMOVED}
    current = {s.id: (s.content_hash, s.status) for s in sources}
    differing = sum(1 for key in set(stored) | set(current) if stored.get(key) != current.get(key))
    if not differing:
        return []
    return [
        Finding(
            "warning",
            "normative-register-stale",
            f"{differing} ADR/rule file(s) differ from the register; run butler-intel normative sync",
        )
    ]


def db_findings(ws: Workspace, root: Path) -> list[Finding]:
    findings = _register_findings(ws, root) + _knowledge_findings(ws) + _secret_findings(ws)
    snapshot = load_snapshot(ws.config.snapshot_path)
    if not snapshot.ok:
        severity = "warning" if snapshot.error.startswith("no snapshot") else "error"
        findings.append(Finding(severity, "snapshot-invalid", f"hooks cannot use the snapshot: {snapshot.error}"))
    return findings
