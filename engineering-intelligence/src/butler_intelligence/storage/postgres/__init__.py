"""PostgreSQL `MemoryStore` adapter — the system of record for engineering memory (ADR-0011).

Imports psycopg, so hook code must never import this package; it is loaded lazily by
`application.open_workspace` and the CLI only.
"""

from __future__ import annotations

from collections.abc import Iterator
from contextlib import contextmanager

import psycopg

from ...domain.memory import MemoryTier
from .connection import applied_migrations, connect, migrate, redacted
from .hypothesis_notes import PgHypothesisNotes
from .links import PgLinks
from .normative import PgNormative
from .phase_reviews import PgPhaseReviews
from .repositories import PgCandidates, PgEvaluations, PgExperiences, PgKnowledge, PgReflections
from .tasks import PgTasks

_TIER_QUERIES: dict[MemoryTier, str] = {
    MemoryTier.EPISODIC: "SELECT kind AS label, count(*) AS n FROM butler_intel.episodes GROUP BY kind",
    MemoryTier.REFLECTIVE: "SELECT 'total' AS label, count(*) AS n FROM butler_intel.reflections",
    MemoryTier.CANDIDATE: "SELECT status AS label, count(*) AS n FROM butler_intel.hypotheses GROUP BY status",
    MemoryTier.KNOWLEDGE: "SELECT status AS label, count(*) AS n FROM butler_intel.knowledge_versions GROUP BY status",
    MemoryTier.PHASE: "SELECT 'reviews' AS label, count(*) AS n FROM butler_intel.phase_reviews",
}


class PostgresStore:
    def __init__(self, conn: psycopg.Connection, url: str) -> None:
        self._conn = conn
        self._url = url

    @property
    def conn(self) -> psycopg.Connection:
        return self._conn

    @property
    def experiences(self) -> PgExperiences:
        return PgExperiences(self._conn)

    @property
    def candidates(self) -> PgCandidates:
        return PgCandidates(self._conn)

    @property
    def knowledge(self) -> PgKnowledge:
        return PgKnowledge(self._conn)

    @property
    def reflections(self) -> PgReflections:
        return PgReflections(self._conn)

    @property
    def evaluations(self) -> PgEvaluations:
        return PgEvaluations(self._conn)

    @property
    def phase_reviews(self) -> PgPhaseReviews:
        return PgPhaseReviews(self._conn)

    @property
    def links(self) -> PgLinks:
        return PgLinks(self._conn)

    @property
    def hypothesis_notes(self) -> PgHypothesisNotes:
        return PgHypothesisNotes(self._conn)

    @property
    def tasks(self) -> PgTasks:
        return PgTasks(self._conn)

    @property
    def normative(self) -> PgNormative:
        return PgNormative(self._conn)

    @contextmanager
    def transaction(self) -> Iterator[None]:
        with self._conn.transaction():
            yield

    def tier_counts(self) -> dict[MemoryTier, dict[str, int]]:
        return {
            tier: {r["label"]: int(r["n"]) for r in self._conn.execute(sql).fetchall() if r["n"]}
            for tier, sql in _TIER_QUERIES.items()
        }

    def describe(self) -> dict[str, object]:
        return {
            "backend": "postgres",
            "database": redacted(self._url),
            "server_version": self._conn.info.server_version,
            "migrations": applied_migrations(self._conn),
        }

    def close(self) -> None:
        self._conn.close()


def open_postgres_store(url: str, run_migrations: bool = True) -> PostgresStore:
    conn = connect(url)
    try:
        if run_migrations:
            migrate(conn)
    except BaseException:
        conn.close()
        raise
    return PostgresStore(conn, url)


__all__ = ["PostgresStore", "open_postgres_store", "redacted"]
