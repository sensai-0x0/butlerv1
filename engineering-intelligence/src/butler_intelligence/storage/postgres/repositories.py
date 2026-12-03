"""Postgres repositories. Parameterised SQL only; table names are module constants."""

from __future__ import annotations

from collections.abc import Mapping, Sequence
from datetime import datetime
from typing import Any

import psycopg
from psycopg.types.json import Jsonb

from ...domain.approval import ApprovalDecision
from ...domain.candidate import UNDECIDED, CandidateStatus, KnowledgeCandidate
from ...domain.evaluation import EvalReport
from ...domain.experience import Experience, ExperienceKind
from ...domain.knowledge import KnowledgeItem, KnowledgeKind, KnowledgeStatus
from ...domain.memory import Authority, Lifecycle, MemoryScope, MemoryType, memory_type_of
from ...domain.reflection import Reflection
from ...retrieval.lexical import TOKEN_RE
from ..codec import (
    attributes_from_json,
    attributes_to_json,
    evidence_from_json,
    evidence_to_json,
    provenance_from_json,
    provenance_to_json,
)
from ..ports import SEARCH_CANDIDATE_LIMIT, StatusFilter, iter_chunks
from .records import candidate_authority, knowledge_authority, knowledge_table, record_params, with_record

Row = Mapping[str, Any]
EXPERIENCE_BATCH = 500
EPISODE_INSERT = with_record(
    "butler_intel.episodes",
    ("session_id", "kind", "summary", "source", "attributes", "occurred_at"),
    idempotent=True,  # re-flushing a journal never duplicates rows
)
HYPOTHESIS_INSERT = with_record(
    "butler_intel.hypotheses",
    (
        "key",
        "kind",
        "title",
        "body",
        "scope",
        "confidence",
        "evidence",
        "proposed_by",
        "source_session",
        "supersedes_key",
        "status",
        "created_at",
        "verification_method",
        "agent",
    ),
)
KNOWLEDGE_COLUMNS = (
    "key",
    "version",
    "kind",
    "title",
    "body",
    "scope",
    "confidence",
    "evidence",
    "provenance",
    "status",
    "supersedes",
    "superseded_by",
    "created_at",
    "agent",
)
REFLECTION_INSERT = with_record("butler_intel.reflections", ("session_id", "payload", "created_at"), idempotent=True)


def _experience(row: Row) -> Experience:
    return Experience(
        id=row["id"],
        session_id=row["session_id"],
        kind=ExperienceKind(row["kind"]),
        summary=row["summary"],
        source=row["source"],
        attributes=attributes_from_json(row["attributes"]),
        occurred_at=row["occurred_at"],
    )


class PgExperiences:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def add(self, experience: Experience) -> Experience:
        self.add_many([experience])
        return experience

    def add_many(self, experiences: Sequence[Experience]) -> int:
        """Idempotent: re-flushing a journal never duplicates rows. Returns rows newly inserted."""
        inserted = 0
        for chunk in iter_chunks(experiences, EXPERIENCE_BATCH):
            with self._conn.transaction(), self._conn.cursor() as cur:
                for e in chunk:
                    cur.execute(
                        EPISODE_INSERT,
                        {
                            **record_params(
                                e.id,
                                MemoryType.EPISODIC,
                                MemoryScope.SESSION,
                                Authority.OBSERVED,
                                Lifecycle.RETAINED_30_DAYS,
                                e.occurred_at,
                            ),
                            "session_id": e.session_id,
                            "kind": e.kind.value,
                            "summary": e.summary,
                            "source": e.source,
                            "attributes": Jsonb(attributes_to_json(e.attributes)),
                            "occurred_at": e.occurred_at,
                        },
                    )
                    inserted += cur.rowcount
        return inserted

    def for_session(self, session_id: str) -> list[Experience]:
        rows = self._conn.execute(
            "SELECT * FROM butler_intel.episodes WHERE session_id = %s ORDER BY occurred_at, seq", (session_id,)
        ).fetchall()
        return [_experience(r) for r in rows]

    def recent(self, limit: int = 100, kind: ExperienceKind | None = None) -> list[Experience]:
        rows = self._conn.execute(
            "SELECT * FROM butler_intel.episodes WHERE (%(kind)s::text IS NULL OR kind = %(kind)s)"
            " ORDER BY occurred_at DESC, seq DESC LIMIT %(limit)s",
            {"kind": kind.value if kind else None, "limit": limit},
        ).fetchall()
        return [_experience(r) for r in rows]

    def prune_before(self, cutoff: datetime) -> int:
        cur = self._conn.execute(
            "DELETE FROM butler_intel.memory_records r USING butler_intel.episodes e"
            " WHERE e.record_id = r.id AND e.occurred_at < %s",
            (cutoff,),
        )
        return cur.rowcount

    def between(self, start: datetime, end: datetime) -> list[Experience]:
        rows = self._conn.execute(
            "SELECT * FROM butler_intel.episodes WHERE occurred_at BETWEEN %s AND %s ORDER BY occurred_at, seq",
            (start, end),
        ).fetchall()
        return [_experience(r) for r in rows]


def _candidate(row: Row) -> KnowledgeCandidate:
    return KnowledgeCandidate(
        id=row["id"],
        key=row["key"],
        kind=KnowledgeKind(row["kind"]),
        title=row["title"],
        body=row["body"],
        scope=tuple(row["scope"]),
        confidence=row["confidence"],
        evidence=evidence_from_json(row["evidence"]),
        proposed_by=row["proposed_by"],
        source_session=row["source_session"],
        supersedes_key=row["supersedes_key"],
        status=CandidateStatus(row["status"]),
        created_at=row["created_at"],
        verification_method=row["verification_method"],
        agent=row["agent"],
    )


class PgCandidates:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def add(self, c: KnowledgeCandidate) -> KnowledgeCandidate:
        lifecycle = Lifecycle.UNTIL_DECIDED if c.is_pending else Lifecycle.PERMANENT
        self._conn.execute(
            HYPOTHESIS_INSERT,
            {
                **record_params(
                    c.id,
                    MemoryType.HYPOTHESIS,
                    MemoryScope.SHARED,
                    candidate_authority(c.status),
                    lifecycle,
                    c.created_at,
                ),
                "key": c.key,
                "kind": c.kind.value,
                "title": c.title,
                "body": c.body,
                "scope": list(c.scope),
                "confidence": c.confidence,
                "evidence": Jsonb(evidence_to_json(c.evidence)),
                "proposed_by": c.proposed_by,
                "source_session": c.source_session,
                "supersedes_key": c.supersedes_key,
                "status": c.status.value,
                "created_at": c.created_at,
                "verification_method": c.verification_method,
                "agent": c.agent,
            },
        )
        return c

    def get(self, candidate_id: str) -> KnowledgeCandidate | None:
        row = self._conn.execute("SELECT * FROM butler_intel.hypotheses WHERE id = %s", (candidate_id,)).fetchone()
        return _candidate(row) if row else None

    def list(self, status: StatusFilter = UNDECIDED) -> list[KnowledgeCandidate]:
        wanted = (
            None
            if status is None
            else sorted(s.value for s in ({status} if isinstance(status, CandidateStatus) else status))
        )
        rows = self._conn.execute(
            "SELECT * FROM butler_intel.hypotheses WHERE (%(s)s::text[] IS NULL OR status = ANY(%(s)s))"
            " ORDER BY created_at, id",
            {"s": wanted},
        ).fetchall()
        return [_candidate(r) for r in rows]

    def pending_for_key(self, key: str) -> list[KnowledgeCandidate]:
        rows = self._conn.execute(
            "SELECT * FROM butler_intel.hypotheses WHERE key = %s"
            " AND status IN ('pending', 'investigating', 'supported', 'refuted')",
            (key,),
        ).fetchall()
        return [_candidate(r) for r in rows]

    def set_status(self, candidate: KnowledgeCandidate) -> None:
        self._conn.execute(
            "UPDATE butler_intel.hypotheses SET status = %s WHERE id = %s", (candidate.status.value, candidate.id)
        )

    def set_verification(self, candidate: KnowledgeCandidate) -> None:
        self._conn.execute(
            "UPDATE butler_intel.hypotheses SET verification_method = %s WHERE id = %s",
            (candidate.verification_method, candidate.id),
        )

    def record_decision(self, d: ApprovalDecision) -> None:
        self._conn.execute(
            "INSERT INTO butler_intel.approvals (id, candidate_id, verdict, reviewer, rationale, decided_at)"
            " VALUES (%s, %s, %s, %s, %s, %s)",
            (d.id, d.candidate_id, d.verdict.value, d.reviewer, d.rationale, d.decided_at),
        )


def _knowledge(row: Row) -> KnowledgeItem:
    return KnowledgeItem(
        id=row["id"],
        key=row["key"],
        version=row["version"],
        kind=KnowledgeKind(row["kind"]),
        title=row["title"],
        body=row["body"],
        scope=tuple(row["scope"]),
        confidence=row["confidence"],
        evidence=evidence_from_json(row["evidence"]),
        provenance=provenance_from_json(row["provenance"]),
        status=KnowledgeStatus(row["status"]),
        supersedes=row["supersedes"],
        superseded_by=row["superseded_by"],
        created_at=row["created_at"],
        agent=row["agent"],
    )


def tsquery_for(terms: Sequence[str]) -> str:
    """OR-query of plain tokens. Terms are re-checked so user text can never inject operators."""
    safe = [t for t in terms if TOKEN_RE.fullmatch(t)]
    return " | ".join(safe)


class PgKnowledge:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def add(self, k: KnowledgeItem) -> KnowledgeItem:
        memory_type = memory_type_of(k.kind)
        self._conn.execute(
            "INSERT INTO butler_intel.knowledge_keys (key, memory_type) VALUES (%s, %s) ON CONFLICT (key) DO NOTHING",
            (k.key, memory_type.value),
        )
        self._conn.execute(
            with_record(knowledge_table(k.kind), KNOWLEDGE_COLUMNS),
            {
                **record_params(
                    k.id,
                    memory_type,
                    MemoryScope.SHARED,
                    knowledge_authority(k.status),
                    Lifecycle.UNTIL_SUPERSEDED,
                    k.created_at,
                ),
                "key": k.key,
                "version": k.version,
                "kind": k.kind.value,
                "title": k.title,
                "body": k.body,
                "scope": list(k.scope),
                "confidence": k.confidence,
                "evidence": Jsonb(evidence_to_json(k.evidence)),
                "provenance": Jsonb(provenance_to_json(k.provenance)),
                "status": k.status.value,
                "supersedes": k.supersedes,
                "superseded_by": k.superseded_by,
                "created_at": k.created_at,
                "agent": k.agent,
            },
        )
        return k

    def update_status(self, k: KnowledgeItem) -> None:
        self._conn.execute(
            f"UPDATE {knowledge_table(k.kind)} SET status = %s, superseded_by = %s WHERE id = %s",
            (k.status.value, k.superseded_by, k.id),
        )

    def get(self, item_id: str) -> KnowledgeItem | None:
        row = self._conn.execute("SELECT * FROM butler_intel.knowledge_versions WHERE id = %s", (item_id,)).fetchone()
        return _knowledge(row) if row else None

    def history(self, key: str) -> list[KnowledgeItem]:
        rows = self._conn.execute(
            "SELECT * FROM butler_intel.knowledge_versions WHERE key = %s ORDER BY version", (key,)
        ).fetchall()
        return [_knowledge(r) for r in rows]

    def active(self, ids: list[str] | None = None) -> list[KnowledgeItem]:
        if ids is not None and not ids:
            return []
        rows = self._conn.execute(
            "SELECT * FROM butler_intel.knowledge_versions WHERE status = 'active'"
            " AND (%(ids)s::text[] IS NULL OR id = ANY(%(ids)s)) ORDER BY key",
            {"ids": ids},
        ).fetchall()
        return [_knowledge(r) for r in rows]

    def search(self, terms: Sequence[str], limit: int = SEARCH_CANDIDATE_LIMIT) -> list[str]:
        query = tsquery_for(terms)
        if not query:
            return []
        rows = self._conn.execute(
            "SELECT id FROM butler_intel.knowledge_versions, to_tsquery('english', %(q)s) eq,"
            " to_tsquery('simple', %(q)s) sq"
            " WHERE status = 'active' AND (search @@ eq OR search @@ sq)"
            " ORDER BY ts_rank(search, eq || sq) DESC, key LIMIT %(limit)s",
            {"q": query, "limit": limit},
        ).fetchall()
        return [r["id"] for r in rows]


class PgReflections:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def add(self, r: Reflection) -> Reflection:
        payload = {
            "experience_count": r.experience_count,
            "failure_count": r.failure_count,
            "tools_used": [list(p) for p in r.tools_used],
            "files_touched": list(r.files_touched),
            "highlights": list(r.highlights),
            "candidate_ids": list(r.candidate_ids),
        }
        self._conn.execute(
            REFLECTION_INSERT,
            {
                **record_params(
                    r.id, MemoryType.EPISODIC, MemoryScope.SESSION, Authority.DERIVED, Lifecycle.PERMANENT, r.created_at
                ),
                "session_id": r.session_id,
                "payload": Jsonb(payload),
                "created_at": r.created_at,
            },
        )
        return r

    def latest(self, session_id: str | None = None) -> Reflection | None:
        row = self._conn.execute(
            "SELECT * FROM butler_intel.reflections WHERE (%(s)s::text IS NULL OR session_id = %(s)s)"
            " ORDER BY created_at DESC, seq DESC LIMIT 1",
            {"s": session_id},
        ).fetchone()
        if row is None:
            return None
        data = row["payload"]
        return Reflection(
            id=row["id"],
            session_id=row["session_id"],
            experience_count=int(data["experience_count"]),
            failure_count=int(data["failure_count"]),
            tools_used=tuple((str(n), int(c)) for n, c in data["tools_used"]),
            files_touched=tuple(str(f) for f in data["files_touched"]),
            highlights=tuple(str(h) for h in data["highlights"]),
            candidate_ids=tuple(str(c) for c in data["candidate_ids"]),
            created_at=row["created_at"],
        )


class PgEvaluations:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def add(self, report: EvalReport) -> EvalReport:
        self._conn.execute(
            "INSERT INTO butler_intel.eval_reports (id, dataset, k, metrics, passed, created_at)"
            " VALUES (%s, %s, %s, %s, %s, %s) ON CONFLICT (id) DO NOTHING",
            (report.id, report.dataset, report.k, Jsonb(dict(report.metrics)), report.passed, report.created_at),
        )
        return report

    def previous_metrics(self, dataset: str, before_id: str | None = None) -> dict[str, float] | None:
        row = self._conn.execute(
            "SELECT metrics FROM butler_intel.eval_reports WHERE dataset = %s AND id <> %s"
            " ORDER BY created_at DESC, seq DESC LIMIT 1",
            (dataset, before_id or ""),
        ).fetchone()
        return None if row is None else {k: float(v) for k, v in row["metrics"].items()}

    def between(self, start: datetime, end: datetime) -> list[EvalReport]:
        rows = self._conn.execute(
            "SELECT * FROM butler_intel.eval_reports WHERE created_at BETWEEN %s AND %s ORDER BY created_at, seq",
            (start, end),
        ).fetchall()
        return [
            EvalReport(
                id=r["id"],
                dataset=r["dataset"],
                k=r["k"],
                results=(),
                metrics=tuple(sorted((str(k), float(v)) for k, v in r["metrics"].items())),
                passed=r["passed"],
                created_at=r["created_at"],
            )
            for r in rows
        ]
