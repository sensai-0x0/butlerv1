"""Repository ports. Use cases depend on these protocols; adapters live in `memory` and `postgres`.

This module is stdlib-only so hook code can type against it without importing a driver.
"""

from __future__ import annotations

from collections.abc import Iterator, Sequence
from contextlib import AbstractContextManager
from datetime import datetime
from typing import Protocol

from ..domain.approval import ApprovalDecision
from ..domain.candidate import UNDECIDED, CandidateStatus, KnowledgeCandidate
from ..domain.evaluation import EvalReport
from ..domain.experience import Experience, ExperienceKind
from ..domain.hypothesis import HypothesisNote
from ..domain.knowledge import KnowledgeItem
from ..domain.link import MemoryLink
from ..domain.memory import MemoryTier
from ..domain.normative import NormSource
from ..domain.phase_review import PhaseReview
from ..domain.reflection import Reflection
from ..domain.task import Task, TaskStatus

SEARCH_CANDIDATE_LIMIT = 200
StatusFilter = CandidateStatus | frozenset[CandidateStatus] | None


class ExperienceSink(Protocol):
    """The narrow write side hooks need: the session journal and Postgres both satisfy it."""

    def add(self, experience: Experience) -> Experience: ...

    def for_session(self, session_id: str) -> list[Experience]: ...


class ExperienceRepository(ExperienceSink, Protocol):
    def add_many(self, experiences: Sequence[Experience]) -> int: ...

    def recent(self, limit: int = 100, kind: ExperienceKind | None = None) -> list[Experience]: ...

    def prune_before(self, cutoff: datetime) -> int: ...

    def between(self, start: datetime, end: datetime) -> list[Experience]:
        """Experiences with start <= occurred_at <= end, oldest first (phase loop input)."""
        ...


class CandidateRepository(Protocol):
    def add(self, candidate: KnowledgeCandidate) -> KnowledgeCandidate: ...

    def get(self, candidate_id: str) -> KnowledgeCandidate | None: ...

    def list(self, status: StatusFilter = UNDECIDED) -> list[KnowledgeCandidate]:
        """One status, a set of statuses (default: everything awaiting a decision), or None for all."""
        ...

    def pending_for_key(self, key: str) -> list[KnowledgeCandidate]: ...

    def set_status(self, candidate: KnowledgeCandidate) -> None: ...

    def set_verification(self, candidate: KnowledgeCandidate) -> None: ...

    def record_decision(self, decision: ApprovalDecision) -> None: ...


class KnowledgeRepository(Protocol):
    def add(self, item: KnowledgeItem) -> KnowledgeItem: ...

    def update_status(self, item: KnowledgeItem) -> None: ...

    def get(self, item_id: str) -> KnowledgeItem | None: ...

    def history(self, key: str) -> list[KnowledgeItem]: ...

    def active(self, ids: list[str] | None = None) -> list[KnowledgeItem]: ...

    def search(self, terms: Sequence[str], limit: int = SEARCH_CANDIDATE_LIMIT) -> list[str]:
        """Ids of active items that may match `terms`. Final ranking happens in `retrieval`."""
        ...


class ReflectionRepository(Protocol):
    def add(self, reflection: Reflection) -> Reflection: ...

    def latest(self, session_id: str | None = None) -> Reflection | None: ...


class EvaluationRepository(Protocol):
    def add(self, report: EvalReport) -> EvalReport: ...

    def previous_metrics(self, dataset: str, before_id: str | None = None) -> dict[str, float] | None: ...

    def between(self, start: datetime, end: datetime) -> list[EvalReport]:
        """Reports created in the window, oldest first, without per-case results."""
        ...


class PhaseReviewRepository(Protocol):
    def add(self, review: PhaseReview) -> PhaseReview: ...

    def latest(self, phase: str | None = None) -> PhaseReview | None: ...

    def list(self, phase: str | None = None) -> list[PhaseReview]: ...


class HypothesisNoteRepository(Protocol):
    def add(self, note: HypothesisNote) -> HypothesisNote: ...

    def for_hypothesis(self, hypothesis_id: str) -> list[HypothesisNote]: ...


class TaskRepository(Protocol):
    def get(self, task_id: str) -> Task | None: ...

    def upsert(self, task: Task) -> Task: ...

    def list(self, statuses: frozenset[TaskStatus] | None = None) -> list[Task]: ...

    def expire_closed_before(self, cutoff: datetime) -> int: ...


class NormativeRepository(Protocol):
    def list(self) -> list[NormSource]: ...

    def apply(self, sources: Sequence[NormSource], synced_at: datetime) -> dict[str, int]:
        """Mirror `sources`: add new, update changed, mark vanished files removed (never delete)."""
        ...


class LinkRepository(Protocol):
    def add(self, link: MemoryLink) -> bool:
        """True when written; False when either record is absent or the link exists. Disallowed pairs raise."""
        ...

    def for_ref(self, ref: str) -> list[MemoryLink]: ...


class MemoryStore(Protocol):
    """One unit of work over every persistent tier of the hierarchy."""

    @property
    def experiences(self) -> ExperienceRepository: ...

    @property
    def candidates(self) -> CandidateRepository: ...

    @property
    def knowledge(self) -> KnowledgeRepository: ...

    @property
    def reflections(self) -> ReflectionRepository: ...

    @property
    def evaluations(self) -> EvaluationRepository: ...

    @property
    def phase_reviews(self) -> PhaseReviewRepository: ...

    @property
    def links(self) -> LinkRepository: ...

    @property
    def hypothesis_notes(self) -> HypothesisNoteRepository: ...

    @property
    def tasks(self) -> TaskRepository: ...

    @property
    def normative(self) -> NormativeRepository: ...

    def transaction(self) -> AbstractContextManager[None]: ...

    def tier_counts(self) -> dict[MemoryTier, dict[str, int]]:
        """Row counts per tier, broken down by status or kind, for `butler-intel memory`."""
        ...

    def describe(self) -> dict[str, object]:
        """Non-secret facts about the backend (never a password or full URL)."""
        ...

    def close(self) -> None: ...


def iter_chunks(items: Sequence[Experience], size: int) -> Iterator[Sequence[Experience]]:
    for start in range(0, len(items), size):
        yield items[start : start + size]
