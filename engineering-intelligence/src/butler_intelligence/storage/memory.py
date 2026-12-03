"""In-process `MemoryStore` adapter for unit tests and dry runs.

It enforces the same invariants the Postgres schema does (unique ids, unique key+version, one
active version per key, append-only approvals, idempotent experience inserts) so the shared
repository contract tests pass against both adapters. It is not persistent.
"""

from __future__ import annotations

from collections import Counter
from collections.abc import Iterator, Sequence
from contextlib import contextmanager
from dataclasses import dataclass, field, replace
from datetime import datetime

from ..domain.approval import ApprovalDecision
from ..domain.candidate import UNDECIDED, CandidateStatus, KnowledgeCandidate
from ..domain.evaluation import EvalReport
from ..domain.experience import Experience, ExperienceKind
from ..domain.hypothesis import HypothesisNote, can_transition
from ..domain.knowledge import KnowledgeItem
from ..domain.link import MemoryLink, link_allowed
from ..domain.memory import MemoryTier, MemoryType, memory_type_of
from ..domain.normative import NormSource, NormStatus
from ..domain.phase_review import PhaseReview
from ..domain.reflection import Reflection
from ..domain.task import Task, TaskStatus
from ..retrieval.lexical import tokenize
from .ports import SEARCH_CANDIDATE_LIMIT, StatusFilter


class IntegrityError(ValueError):
    """Raised where Postgres would raise a constraint violation."""


@dataclass
class _Tables:
    experiences: dict[str, Experience] = field(default_factory=dict)
    candidates: dict[str, KnowledgeCandidate] = field(default_factory=dict)
    knowledge: dict[str, KnowledgeItem] = field(default_factory=dict)
    approvals: dict[str, ApprovalDecision] = field(default_factory=dict)
    reflections: dict[str, Reflection] = field(default_factory=dict)
    evaluations: dict[str, EvalReport] = field(default_factory=dict)
    phase_reviews: dict[str, PhaseReview] = field(default_factory=dict)
    refs: dict[str, MemoryType] = field(default_factory=dict)  # every record's type, like memory_records
    links: dict[tuple[str, str, str], MemoryLink] = field(default_factory=dict)
    notes: dict[int, HypothesisNote] = field(default_factory=dict)
    tasks: dict[str, Task] = field(default_factory=dict)
    norms: dict[str, NormSource] = field(default_factory=dict)

    def copy(self) -> _Tables:
        return _Tables(**{name: dict(table) for name, table in vars(self).items()})


class _Experiences:
    def __init__(self, t: _Tables) -> None:
        self._t = t

    def add(self, experience: Experience) -> Experience:
        if experience.id not in self._t.experiences:  # idempotent, like ON CONFLICT DO NOTHING
            self._t.experiences[experience.id] = experience
            self._t.refs[experience.id] = MemoryType.EPISODIC
        return experience

    def add_many(self, experiences: Sequence[Experience]) -> int:
        before = len(self._t.experiences)
        for exp in experiences:
            self.add(exp)
        return len(self._t.experiences) - before

    def for_session(self, session_id: str) -> list[Experience]:
        return [e for e in self._t.experiences.values() if e.session_id == session_id]

    def recent(self, limit: int = 100, kind: ExperienceKind | None = None) -> list[Experience]:
        rows = [e for e in self._t.experiences.values() if kind is None or e.kind is kind]
        ordered = sorted(enumerate(rows), key=lambda p: (p[1].occurred_at, p[0]), reverse=True)
        return [e for _, e in ordered][:limit]

    def prune_before(self, cutoff: datetime) -> int:
        doomed = [k for k, e in self._t.experiences.items() if e.occurred_at < cutoff]
        for key in doomed:
            del self._t.experiences[key]
            del self._t.refs[key]
        gone = set(doomed)
        for link_key in [k for k in self._t.links if k[0] in gone or k[1] in gone]:
            del self._t.links[link_key]
        return len(doomed)

    def between(self, start: datetime, end: datetime) -> list[Experience]:
        rows = [e for e in self._t.experiences.values() if start <= e.occurred_at <= end]
        return sorted(rows, key=lambda e: e.occurred_at)


class _Candidates:
    def __init__(self, t: _Tables) -> None:
        self._t = t

    def add(self, candidate: KnowledgeCandidate) -> KnowledgeCandidate:
        if candidate.id in self._t.candidates:
            raise IntegrityError(f"duplicate candidate id {candidate.id}")
        self._t.candidates[candidate.id] = candidate
        self._t.refs[candidate.id] = MemoryType.HYPOTHESIS
        return candidate

    def get(self, candidate_id: str) -> KnowledgeCandidate | None:
        return self._t.candidates.get(candidate_id)

    def list(self, status: StatusFilter = UNDECIDED) -> list[KnowledgeCandidate]:
        wanted = None if status is None else ({status} if isinstance(status, CandidateStatus) else status)
        rows = [c for c in self._t.candidates.values() if wanted is None or c.status in wanted]
        return sorted(rows, key=lambda c: c.created_at)

    def pending_for_key(self, key: str) -> list[KnowledgeCandidate]:
        return [c for c in self._t.candidates.values() if c.key == key and c.is_pending]

    def set_status(self, candidate: KnowledgeCandidate) -> None:
        current = self._t.candidates[candidate.id]
        if candidate.status is not current.status and not can_transition(current.status, candidate.status):
            raise IntegrityError(f"candidate {current.id} cannot move from {current.status} to {candidate.status}")
        self._t.candidates[candidate.id] = replace(current, status=candidate.status)

    def set_verification(self, candidate: KnowledgeCandidate) -> None:
        current = self._t.candidates[candidate.id]
        self._t.candidates[candidate.id] = replace(current, verification_method=candidate.verification_method)

    def record_decision(self, decision: ApprovalDecision) -> None:
        if decision.candidate_id not in self._t.candidates:
            raise IntegrityError("approval references an unknown candidate")
        if decision.id in self._t.approvals:
            raise IntegrityError("approvals are append-only")
        self._t.approvals[decision.id] = decision


class _Knowledge:
    def __init__(self, t: _Tables) -> None:
        self._t = t

    def add(self, item: KnowledgeItem) -> KnowledgeItem:
        if item.id in self._t.knowledge:
            raise IntegrityError(f"duplicate knowledge id {item.id}")
        if any(k.key == item.key and k.version == item.version for k in self._t.knowledge.values()):
            raise IntegrityError(f"duplicate version {item.key} v{item.version}")
        if item.is_active and any(k.key == item.key and k.is_active for k in self._t.knowledge.values()):
            raise IntegrityError(f"key {item.key} already has an active version")
        memory_type = memory_type_of(item.kind)
        if any(memory_type_of(k.kind) is not memory_type for k in self._t.knowledge.values() if k.key == item.key):
            raise IntegrityError(f"key {item.key} already belongs to another memory type")
        self._t.knowledge[item.id] = item
        self._t.refs[item.id] = memory_type
        return item

    def update_status(self, item: KnowledgeItem) -> None:
        current = self._t.knowledge[item.id]
        self._t.knowledge[item.id] = replace(current, status=item.status, superseded_by=item.superseded_by)

    def get(self, item_id: str) -> KnowledgeItem | None:
        return self._t.knowledge.get(item_id)

    def history(self, key: str) -> list[KnowledgeItem]:
        return sorted((k for k in self._t.knowledge.values() if k.key == key), key=lambda k: k.version)

    def active(self, ids: list[str] | None = None) -> list[KnowledgeItem]:
        rows = [k for k in self._t.knowledge.values() if k.is_active]
        if ids is not None:
            wanted = set(ids)
            rows = [k for k in rows if k.id in wanted]
        return sorted(rows, key=lambda k: k.key)

    def search(self, terms: Sequence[str], limit: int = SEARCH_CANDIDATE_LIMIT) -> list[str]:
        wanted = set(terms)
        hits = [k.id for k in self.active() if wanted & set(tokenize(f"{k.title} {k.body} {' '.join(k.scope)}"))]
        return hits[:limit]


class _Reflections:
    def __init__(self, t: _Tables) -> None:
        self._t = t

    def add(self, reflection: Reflection) -> Reflection:
        if reflection.id not in self._t.reflections:
            self._t.reflections[reflection.id] = reflection
            self._t.refs[reflection.id] = MemoryType.EPISODIC
        return reflection

    def latest(self, session_id: str | None = None) -> Reflection | None:
        rows = [r for r in self._t.reflections.values() if session_id is None or r.session_id == session_id]
        return rows[-1] if rows else None


class _Evaluations:
    def __init__(self, t: _Tables) -> None:
        self._t = t

    def add(self, report: EvalReport) -> EvalReport:
        self._t.evaluations.setdefault(report.id, report)
        return report

    def previous_metrics(self, dataset: str, before_id: str | None = None) -> dict[str, float] | None:
        rows = [r for r in self._t.evaluations.values() if r.dataset == dataset and r.id != (before_id or "")]
        return dict(rows[-1].metrics) if rows else None

    def between(self, start: datetime, end: datetime) -> list[EvalReport]:
        rows = [r for r in self._t.evaluations.values() if start <= r.created_at <= end]
        return sorted(rows, key=lambda r: r.created_at)


class _PhaseReviews:
    def __init__(self, t: _Tables) -> None:
        self._t = t

    def add(self, review: PhaseReview) -> PhaseReview:
        if review.id in self._t.phase_reviews:
            raise IntegrityError("phase reviews are append-only")
        self._t.phase_reviews[review.id] = review
        self._t.refs[review.id] = MemoryType.SEMANTIC
        return review

    def list(self, phase: str | None = None) -> list[PhaseReview]:
        return [r for r in self._t.phase_reviews.values() if phase is None or r.phase == phase]

    def latest(self, phase: str | None = None) -> PhaseReview | None:
        rows = self.list(phase)
        return rows[-1] if rows else None


class _Notes:
    def __init__(self, t: _Tables) -> None:
        self._t = t

    def add(self, note: HypothesisNote) -> HypothesisNote:
        if note.hypothesis_id not in self._t.candidates:
            raise IntegrityError("note references an unknown hypothesis")
        self._t.notes[len(self._t.notes)] = note
        return note

    def for_hypothesis(self, hypothesis_id: str) -> list[HypothesisNote]:
        return [n for n in self._t.notes.values() if n.hypothesis_id == hypothesis_id]


class _Tasks:
    def __init__(self, t: _Tables) -> None:
        self._t = t

    def get(self, task_id: str) -> Task | None:
        return self._t.tasks.get(task_id)

    def upsert(self, task: Task) -> Task:
        parent = task.parent_id if task.parent_id in self._t.tasks else None
        self._t.tasks[task.id] = replace(task, parent_id=parent, event_ids=())
        self._t.refs[task.id] = MemoryType.TASK_STATE
        return task

    def list(self, statuses: frozenset[TaskStatus] | None = None) -> list[Task]:
        rows = [t for t in self._t.tasks.values() if statuses is None or t.status in statuses]
        return sorted(rows, key=lambda t: t.updated_at, reverse=True)

    def expire_closed_before(self, cutoff: datetime) -> int:
        doomed = {k for k, t in self._t.tasks.items() if t.closed_at is not None and t.closed_at < cutoff}
        for key in doomed:
            del self._t.tasks[key]
            del self._t.refs[key]
        for link_key in [k for k in self._t.links if k[0] in doomed or k[1] in doomed]:
            del self._t.links[link_key]
        return len(doomed)


class _Normative:
    def __init__(self, t: _Tables) -> None:
        self._t = t

    def list(self) -> list[NormSource]:
        return sorted(self._t.norms.values(), key=lambda n: (n.kind.value, n.number or 0, n.id))

    def apply(self, sources: Sequence[NormSource], synced_at: datetime) -> dict[str, int]:
        counts = {"added": 0, "updated": 0, "unchanged": 0, "removed": 0}
        seen = set()
        for source in sources:
            seen.add(source.id)
            current = self._t.norms.get(source.id)
            stored = replace(source, supersedes_numbers=())
            key = "added" if current is None else "unchanged" if current == stored else "updated"
            counts[key] += 1
            self._t.norms[source.id] = stored
            self._t.refs[source.id] = MemoryType.NORMATIVE
        for ref, norm in list(self._t.norms.items()):
            if ref not in seen and norm.status is not NormStatus.REMOVED:
                self._t.norms[ref] = replace(norm, status=NormStatus.REMOVED)
                counts["removed"] += 1
        return counts


class _Links:
    def __init__(self, t: _Tables) -> None:
        self._t = t

    def add(self, link: MemoryLink) -> bool:
        source, target = self._t.refs.get(link.source_ref), self._t.refs.get(link.target_ref)
        if source is None or target is None:
            return False
        if not link_allowed(link.relation, source, target):
            raise IntegrityError(f"a {link.relation.value} link cannot join {source.value} to {target.value}")
        key = (link.source_ref, link.target_ref, link.relation.value)
        if key in self._t.links:
            return False
        self._t.links[key] = link
        return True

    def for_ref(self, ref: str) -> list[MemoryLink]:
        return [link for link in self._t.links.values() if ref in (link.source_ref, link.target_ref)]


class InMemoryStore:
    def __init__(self) -> None:
        self._tables = _Tables()

    @property
    def experiences(self) -> _Experiences:
        return _Experiences(self._tables)

    @property
    def candidates(self) -> _Candidates:
        return _Candidates(self._tables)

    @property
    def knowledge(self) -> _Knowledge:
        return _Knowledge(self._tables)

    @property
    def reflections(self) -> _Reflections:
        return _Reflections(self._tables)

    @property
    def evaluations(self) -> _Evaluations:
        return _Evaluations(self._tables)

    @property
    def phase_reviews(self) -> _PhaseReviews:
        return _PhaseReviews(self._tables)

    @property
    def links(self) -> _Links:
        return _Links(self._tables)

    @property
    def hypothesis_notes(self) -> _Notes:
        return _Notes(self._tables)

    @property
    def tasks(self) -> _Tasks:
        return _Tasks(self._tables)

    @property
    def normative(self) -> _Normative:
        return _Normative(self._tables)

    @contextmanager
    def transaction(self) -> Iterator[None]:
        saved = self._tables.copy()
        try:
            yield
        except BaseException:
            self._tables = saved
            raise

    def tier_counts(self) -> dict[MemoryTier, dict[str, int]]:
        t = self._tables
        return {
            MemoryTier.EPISODIC: dict(Counter(e.kind.value for e in t.experiences.values())),
            MemoryTier.REFLECTIVE: {"total": len(t.reflections)},
            MemoryTier.CANDIDATE: dict(Counter(c.status.value for c in t.candidates.values())),
            MemoryTier.KNOWLEDGE: dict(Counter(k.status.value for k in t.knowledge.values())),
            MemoryTier.PHASE: {"reviews": len(t.phase_reviews)} if t.phase_reviews else {},
        }

    def describe(self) -> dict[str, object]:
        return {"backend": "memory", "persistent": False}

    def close(self) -> None:
        return None
