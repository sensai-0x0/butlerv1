"""Candidate and approval-decision persistence."""

from __future__ import annotations

import sqlite3

from ...domain._common import iso, parse_iso
from ...domain.approval import ApprovalDecision
from ...domain.candidate import CandidateStatus, KnowledgeCandidate
from ...domain.knowledge import KnowledgeKind
from ..database import Database
from ._codec import dump_evidence, dump_strings, load_evidence, load_strings


def _row_to_candidate(row: sqlite3.Row) -> KnowledgeCandidate:
    return KnowledgeCandidate(
        id=row["id"],
        key=row["key"],
        kind=KnowledgeKind(row["kind"]),
        title=row["title"],
        body=row["body"],
        scope=load_strings(row["scope"]),
        confidence=row["confidence"],
        evidence=load_evidence(row["evidence"]),
        proposed_by=row["proposed_by"],
        source_session=row["source_session"],
        supersedes_key=row["supersedes_key"],
        status=CandidateStatus(row["status"]),
        created_at=parse_iso(row["created_at"]),
    )


class CandidateRepository:
    def __init__(self, db: Database) -> None:
        self._db = db

    def add(self, c: KnowledgeCandidate) -> KnowledgeCandidate:
        self._db.conn.execute(
            "INSERT INTO candidates (id, key, kind, title, body, scope, confidence, evidence, proposed_by,"
            " source_session, supersedes_key, status, created_at) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)",
            (
                c.id,
                c.key,
                c.kind.value,
                c.title,
                c.body,
                dump_strings(c.scope),
                c.confidence,
                dump_evidence(c.evidence),
                c.proposed_by,
                c.source_session,
                c.supersedes_key,
                c.status.value,
                iso(c.created_at),
            ),
        )
        return c

    def get(self, candidate_id: str) -> KnowledgeCandidate | None:
        row = self._db.conn.execute("SELECT * FROM candidates WHERE id = ?", (candidate_id,)).fetchone()
        return _row_to_candidate(row) if row else None

    def list(self, status: CandidateStatus | None = CandidateStatus.PENDING) -> list[KnowledgeCandidate]:
        if status is None:
            rows = self._db.conn.execute("SELECT * FROM candidates ORDER BY created_at").fetchall()
        else:
            rows = self._db.conn.execute(
                "SELECT * FROM candidates WHERE status = ? ORDER BY created_at", (status.value,)
            ).fetchall()
        return [_row_to_candidate(r) for r in rows]

    def pending_for_key(self, key: str) -> list[KnowledgeCandidate]:
        rows = self._db.conn.execute("SELECT * FROM candidates WHERE key = ? AND status = 'pending'", (key,)).fetchall()
        return [_row_to_candidate(r) for r in rows]

    def set_status(self, candidate: KnowledgeCandidate) -> None:
        self._db.conn.execute("UPDATE candidates SET status = ? WHERE id = ?", (candidate.status.value, candidate.id))

    def record_decision(self, decision: ApprovalDecision) -> None:
        self._db.conn.execute(
            "INSERT INTO approvals (id, candidate_id, verdict, reviewer, rationale, decided_at)"
            " VALUES (?, ?, ?, ?, ?, ?)",
            (
                decision.id,
                decision.candidate_id,
                decision.verdict.value,
                decision.reviewer,
                decision.rationale,
                iso(decision.decided_at),
            ),
        )
