"""Use cases. Each depends on a `Workspace` (repositories + config + clock), never on raw SQL."""

from __future__ import annotations

from collections.abc import Callable
from dataclasses import dataclass, field
from datetime import datetime

from ..config import Config
from ..domain._common import utc_now
from ..storage.database import Database, open_database
from ..storage.repositories import (
    CandidateRepository,
    EvaluationRepository,
    ExperienceRepository,
    KnowledgeRepository,
    ReflectionRepository,
)

Clock = Callable[[], datetime]


@dataclass(frozen=True)
class Workspace:
    config: Config
    db: Database
    clock: Clock = field(default=utc_now)

    @property
    def experiences(self) -> ExperienceRepository:
        return ExperienceRepository(self.db)

    @property
    def candidates(self) -> CandidateRepository:
        return CandidateRepository(self.db)

    @property
    def knowledge(self) -> KnowledgeRepository:
        return KnowledgeRepository(self.db)

    @property
    def reflections(self) -> ReflectionRepository:
        return ReflectionRepository(self.db)

    @property
    def evaluations(self) -> EvaluationRepository:
        return EvaluationRepository(self.db)

    def close(self) -> None:
        self.db.close()

    def __enter__(self) -> Workspace:
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()


def open_workspace(config: Config, clock: Clock = utc_now) -> Workspace:
    return Workspace(config=config, db=open_database(config.db_path), clock=clock)
