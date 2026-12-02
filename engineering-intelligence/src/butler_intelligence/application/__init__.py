"""Use cases. Each depends on a `Workspace` (a `MemoryStore` + config + clock), never on raw SQL.

Hook code imports modules from this package, so nothing here may import a database driver at
module level; `open_workspace` loads the Postgres adapter lazily.
"""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import datetime
from typing import Protocol

from ..config import ENV_DATABASE_URL, Config
from ..domain._common import utc_now
from ..storage.ports import (
    CandidateRepository,
    EvaluationRepository,
    ExperienceRepository,
    ExperienceSink,
    KnowledgeRepository,
    MemoryStore,
    ReflectionRepository,
)

Clock = Callable[[], datetime]


class StorageUnavailable(RuntimeError):
    """No database is configured, or it could not be reached."""


class CaptureContext(Protocol):
    """What capture needs: satisfied by `Workspace` (Postgres) and `HookContext` (local journal)."""

    @property
    def config(self) -> Config: ...

    @property
    def clock(self) -> Clock: ...

    @property
    def experiences(self) -> ExperienceSink: ...


@dataclass(frozen=True)
class HookContext:
    """Working-memory context for hooks: writes go to the session journal, never the database."""

    config: Config
    experiences: ExperienceSink
    clock: Clock = field(default=utc_now)


@dataclass(frozen=True)
class Workspace:
    config: Config
    store: MemoryStore
    clock: Clock = field(default=utc_now)

    @property
    def experiences(self) -> ExperienceRepository:
        return self.store.experiences

    @property
    def candidates(self) -> CandidateRepository:
        return self.store.candidates

    @property
    def knowledge(self) -> KnowledgeRepository:
        return self.store.knowledge

    @property
    def reflections(self) -> ReflectionRepository:
        return self.store.reflections

    @property
    def evaluations(self) -> EvaluationRepository:
        return self.store.evaluations

    def close(self) -> None:
        self.store.close()

    def __enter__(self) -> Workspace:
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()


def open_workspace(config: Config, clock: Clock = utc_now, run_migrations: bool = True) -> Workspace:
    """Connect to the configured Postgres database (migrating it unless told not to)."""
    if not config.has_database:
        raise StorageUnavailable(
            f"{ENV_DATABASE_URL} is not set. Point it at a PostgreSQL database "
            "(see docs/engineering-intelligence/operations/intelligence-postgres.md)."
        )
    import psycopg

    from ..storage.postgres import open_postgres_store, redacted

    try:
        store = open_postgres_store(config.database_url, run_migrations=run_migrations)
    except psycopg.OperationalError as exc:
        raise StorageUnavailable(f"cannot reach {redacted(config.database_url)}: {type(exc).__name__}") from exc
    return Workspace(config=config, store=store, clock=clock)
