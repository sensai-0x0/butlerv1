"""Read-only reader for the pre-ADR-0011 SQLite store, used once by `butler-intel import-sqlite`.

Opens the file read-only and decodes every row through the domain constructors, so a corrupt
or hand-edited legacy row is reported instead of imported.
"""

from __future__ import annotations

import json
import sqlite3
from collections.abc import Iterator
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path

from ..domain._common import parse_iso
from ..domain.approval import ApprovalDecision, Verdict
from ..domain.candidate import CandidateStatus, KnowledgeCandidate
from ..domain.evaluation import EvalReport
from ..domain.experience import Experience, ExperienceKind
from ..domain.knowledge import KnowledgeItem, KnowledgeKind, KnowledgeStatus
from ..domain.reflection import Reflection
from .codec import attributes_from_json, evidence_from_json, provenance_from_json

LEGACY_TABLES = ("experiences", "candidates", "approvals", "knowledge", "reflections", "eval_reports")


@dataclass(frozen=True, slots=True)
class LegacyData:
    experiences: tuple[Experience, ...]
    candidates: tuple[KnowledgeCandidate, ...]
    approvals: tuple[ApprovalDecision, ...]
    knowledge: tuple[KnowledgeItem, ...]
    reflections: tuple[Reflection, ...]
    evaluations: tuple[EvalReport, ...]


@contextmanager
def _open_readonly(path: Path) -> Iterator[sqlite3.Connection]:
    if not path.is_file():
        raise FileNotFoundError(f"no legacy database at {path}")
    conn = sqlite3.connect(f"{path.resolve().as_uri()}?mode=ro", uri=True)
    conn.row_factory = sqlite3.Row
    try:
        missing = [
            t
            for t in LEGACY_TABLES
            if not conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (t,)).fetchone()
        ]
        if missing:
            raise ValueError(f"{path} is not a butler-intelligence database (missing {', '.join(missing)})")
        yield conn
    finally:
        conn.close()


def _rows(conn: sqlite3.Connection, table: str, order: str) -> list[sqlite3.Row]:
    return conn.execute(f"SELECT * FROM {table} ORDER BY {order}").fetchall()


def _experience(r: sqlite3.Row) -> Experience:
    return Experience(
        id=r["id"],
        session_id=r["session_id"],
        kind=ExperienceKind(r["kind"]),
        summary=r["summary"],
        source=r["source"],
        attributes=attributes_from_json(json.loads(r["attributes"] or "{}")),
        occurred_at=parse_iso(r["occurred_at"]),
    )


def _candidate(r: sqlite3.Row) -> KnowledgeCandidate:
    return KnowledgeCandidate(
        id=r["id"],
        key=r["key"],
        kind=KnowledgeKind(r["kind"]),
        title=r["title"],
        body=r["body"],
        scope=tuple(json.loads(r["scope"] or "[]")),
        confidence=float(r["confidence"]),
        evidence=evidence_from_json(json.loads(r["evidence"] or "[]")),
        proposed_by=r["proposed_by"],
        source_session=r["source_session"],
        supersedes_key=r["supersedes_key"],
        status=CandidateStatus(r["status"]),
        created_at=parse_iso(r["created_at"]),
    )


def _approval(r: sqlite3.Row) -> ApprovalDecision:
    return ApprovalDecision(
        id=r["id"],
        candidate_id=r["candidate_id"],
        verdict=Verdict(r["verdict"]),
        reviewer=r["reviewer"],
        rationale=r["rationale"],
        decided_at=parse_iso(r["decided_at"]),
    )


def _knowledge(r: sqlite3.Row) -> KnowledgeItem:
    return KnowledgeItem(
        id=r["id"],
        key=r["key"],
        version=int(r["version"]),
        kind=KnowledgeKind(r["kind"]),
        title=r["title"],
        body=r["body"],
        scope=tuple(json.loads(r["scope"] or "[]")),
        confidence=float(r["confidence"]),
        evidence=evidence_from_json(json.loads(r["evidence"] or "[]")),
        provenance=provenance_from_json(json.loads(r["provenance"])),
        status=KnowledgeStatus(r["status"]),
        supersedes=r["supersedes"],
        superseded_by=r["superseded_by"],
        created_at=parse_iso(r["created_at"]),
    )


def _reflection(r: sqlite3.Row) -> Reflection:
    data = json.loads(r["payload"])
    return Reflection(
        id=r["id"],
        session_id=r["session_id"],
        experience_count=int(data["experience_count"]),
        failure_count=int(data["failure_count"]),
        tools_used=tuple((str(n), int(c)) for n, c in data["tools_used"]),
        files_touched=tuple(data["files_touched"]),
        highlights=tuple(data["highlights"]),
        candidate_ids=tuple(data["candidate_ids"]),
        created_at=parse_iso(r["created_at"]),
    )


def _evaluation(r: sqlite3.Row) -> EvalReport:
    metrics = json.loads(r["metrics"])
    return EvalReport(
        id=r["id"],
        dataset=r["dataset"],
        k=int(r["k"]),
        results=(),
        metrics=tuple(sorted((str(k), float(v)) for k, v in metrics.items())),
        passed=bool(r["passed"]),
        created_at=parse_iso(r["created_at"]),
    )


def read_legacy(path: Path) -> LegacyData:
    with _open_readonly(path) as conn:
        return LegacyData(
            experiences=tuple(_experience(r) for r in _rows(conn, "experiences", "occurred_at, rowid")),
            candidates=tuple(_candidate(r) for r in _rows(conn, "candidates", "created_at, rowid")),
            approvals=tuple(_approval(r) for r in _rows(conn, "approvals", "decided_at, rowid")),
            knowledge=tuple(_knowledge(r) for r in _rows(conn, "knowledge", "key, version")),
            reflections=tuple(_reflection(r) for r in _rows(conn, "reflections", "created_at, rowid")),
            evaluations=tuple(_evaluation(r) for r in _rows(conn, "eval_reports", "created_at, rowid")),
        )
