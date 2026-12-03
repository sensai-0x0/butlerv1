"""Task-state memory (butlers-memory.md, type 6): what is happening now. The most temporary type.

Agents record task events in the session journal (`butler-intel task …`); the flush worker folds them
into the current state in PostgreSQL. A session that ends with unfinished tasks marks them
`interrupted` (resumable later); interrupted tasks left untouched become `abandoned`; finished tasks
expire. Task state never becomes permanent knowledge.

    active ⇄ blocked
      │  ╲     │
      ▼   ╲    ▼
    done   ╲ interrupted ──► active (resumed)
            ▼    │
         abandoned ◄┘
"""

from __future__ import annotations

import re
from collections.abc import Iterable, Mapping
from dataclasses import dataclass, field, replace
from datetime import datetime
from enum import StrEnum

from ._common import freeze_attributes, new_id, utc_now
from .experience import MAX_SUMMARY_CHARS, Experience, ExperienceKind

MAX_TITLE_CHARS = 140
MAX_NOTE_CHARS = 280
MAX_BLOCKERS = 5
TASK_ID_RE = re.compile(r"^task_[0-9a-f]{16}$")
SOURCE = "task"


class TaskStatus(StrEnum):
    ACTIVE = "active"
    BLOCKED = "blocked"
    INTERRUPTED = "interrupted"  # its session ended before it finished; can be resumed
    DONE = "done"
    ABANDONED = "abandoned"


T = TaskStatus
MOVES: dict[TaskStatus, frozenset[TaskStatus]] = {
    T.ACTIVE: frozenset({T.BLOCKED, T.INTERRUPTED, T.DONE, T.ABANDONED}),
    T.BLOCKED: frozenset({T.ACTIVE, T.INTERRUPTED, T.DONE, T.ABANDONED}),
    T.INTERRUPTED: frozenset({T.ACTIVE, T.ABANDONED}),
    T.DONE: frozenset(),
    T.ABANDONED: frozenset(),
}
OPEN = frozenset({T.ACTIVE, T.BLOCKED, T.INTERRUPTED})


def can_move(current: TaskStatus, target: TaskStatus) -> bool:
    return target in MOVES[current]


@dataclass(frozen=True, slots=True)
class Task:
    title: str
    session_id: str
    owner: str = ""
    status: TaskStatus = TaskStatus.ACTIVE
    parent_id: str | None = None
    blockers: tuple[str, ...] = ()
    checkpoint: str = ""
    created_at: datetime = field(default_factory=utc_now)
    updated_at: datetime = field(default_factory=utc_now)
    closed_at: datetime | None = None
    event_ids: tuple[str, ...] = ()  # the journal events (episodes) that shaped it
    id: str = field(default_factory=lambda: new_id("task"))

    def __post_init__(self) -> None:
        if not self.title.strip() or len(self.title) > MAX_TITLE_CHARS:
            raise ValueError(f"task title is required and must be <= {MAX_TITLE_CHARS} chars")
        if not TASK_ID_RE.match(self.id):
            raise ValueError("task id must look like task_<16 hex>")
        if self.parent_id is not None and not TASK_ID_RE.match(self.parent_id):
            raise ValueError("parent task id must look like task_<16 hex>")
        if len(self.checkpoint) > MAX_NOTE_CHARS or len(self.blockers) > MAX_BLOCKERS:
            raise ValueError("checkpoint or blockers too long")

    @property
    def is_open(self) -> bool:
        return self.status in OPEN


def task_event(
    task_id: str, session_id: str, action: str, at: datetime, title: str = "", **attrs: str | None
) -> Experience:
    """One journal record. `action` is a target status, `start` or `checkpoint`."""
    attributes = freeze_attributes({"task_id": task_id, "action": action, "title": title or None, **attrs})
    label = title or task_id
    return Experience(
        session_id=session_id,
        kind=ExperienceKind.TASK,
        summary=f"task {action}: {label}"[:MAX_SUMMARY_CHARS],
        source=SOURCE,
        attributes=attributes,
        occurred_at=at,
    )


def _apply(task: Task, e: Experience) -> Task:
    action, note = e.attr("action"), e.attr("note")
    stamped = replace(task, updated_at=e.occurred_at, session_id=e.session_id, event_ids=(*task.event_ids, e.id))
    if action == "checkpoint":
        return replace(stamped, checkpoint=note[:MAX_NOTE_CHARS])
    try:
        target = TaskStatus(action)
    except ValueError:
        return task
    if not can_move(task.status, target):
        return task  # an impossible move (stale or tampered record) is ignored
    blockers = (*task.blockers, note)[-MAX_BLOCKERS:] if target is T.BLOCKED and note else ()
    closed = e.occurred_at if target in (T.DONE, T.ABANDONED) else None
    return replace(stamped, status=target, blockers=blockers if target is T.BLOCKED else (), closed_at=closed)


def fold_tasks(events: Iterable[Experience], known: Mapping[str, Task] | None = None) -> dict[str, Task]:
    """Replay task events over `known` state. Events for unknown, never-started tasks are dropped."""
    tasks: dict[str, Task] = dict(known or {})
    for e in events:
        if e.kind is not ExperienceKind.TASK:
            continue
        task_id = e.attr("task_id")
        if e.attr("action") == "start" and task_id not in tasks:
            try:
                tasks[task_id] = Task(
                    id=task_id,
                    title=e.attr("title"),
                    session_id=e.session_id,
                    owner=e.attr("owner"),
                    parent_id=e.attr("parent_id") or None,
                    created_at=e.occurred_at,
                    updated_at=e.occurred_at,
                    event_ids=(e.id,),
                )
            except ValueError:
                continue
        elif task_id in tasks:
            tasks[task_id] = _apply(tasks[task_id], e)
    return tasks
