"""Use case: track task state in the session journal (stdlib-only; no database).

`butler-intel task …` records events; the flush worker folds them into PostgreSQL. Tasks from earlier
sessions can be resumed by id: the event is recorded here and validated against the database on flush
(an unknown id is dropped there).
"""

from __future__ import annotations

from ..domain.task import (
    MAX_NOTE_CHARS,
    MAX_TITLE_CHARS,
    TASK_ID_RE,
    Task,
    TaskStatus,
    can_move,
    fold_tasks,
    task_event,
)
from ..ingestion.redaction import contains_secret, redact
from ..storage.ports import ExperienceSink
from . import CaptureContext


class TaskError(ValueError):
    """A task event could not be recorded as asked."""


def _clean(text: str, limit: int, label: str, required: bool = True) -> str:
    collapsed = " ".join(text.split())
    if required and not collapsed:
        raise TaskError(f"a {label} is required")
    if len(collapsed) > limit:
        raise TaskError(f"{label} exceeds {limit} chars")
    if contains_secret(collapsed):
        raise TaskError(f"{label} appears to contain a secret")
    return redact(collapsed, max_chars=limit)


def session_tasks(sink: ExperienceSink, session_id: str) -> list[Task]:
    return list(fold_tasks(sink.for_session(session_id)).values())


def _check_id(task_id: str) -> None:
    if not TASK_ID_RE.match(task_id):
        raise TaskError("task id must look like task_<16 hex>")


def start(ctx: CaptureContext, session_id: str, title: str, owner: str = "", parent_id: str | None = None) -> Task:
    if parent_id is not None:
        _check_id(parent_id)
    try:
        task = Task(
            title=_clean(title, MAX_TITLE_CHARS, "title"),
            session_id=session_id,
            owner=owner.strip(),
            parent_id=parent_id,
            created_at=ctx.clock(),
            updated_at=ctx.clock(),
        )
    except ValueError as exc:
        raise TaskError(str(exc)) from exc
    ctx.experiences.add(
        task_event(
            task.id,
            session_id,
            "start",
            task.created_at,
            title=task.title,
            owner=task.owner or None,
            parent_id=parent_id,
        )
    )
    return task


def _record(ctx: CaptureContext, session_id: str, task_id: str, action: str, note: str = "") -> Task | None:
    """Validate against this session's view when the task is known here, then append the event."""
    _check_id(task_id)
    known = {t.id: t for t in session_tasks(ctx.experiences, session_id)}.get(task_id)
    if known is not None and action != "checkpoint" and not can_move(known.status, TaskStatus(action)):
        raise TaskError(f"task {task_id} cannot move from {known.status.value} to {action}")
    ctx.experiences.add(task_event(task_id, session_id, action, ctx.clock(), note=note or None))
    return {t.id: t for t in session_tasks(ctx.experiences, session_id)}.get(task_id)


def block(ctx: CaptureContext, session_id: str, task_id: str, reason: str) -> Task | None:
    return _record(ctx, session_id, task_id, TaskStatus.BLOCKED.value, _clean(reason, MAX_NOTE_CHARS, "reason"))


def resume(ctx: CaptureContext, session_id: str, task_id: str) -> Task | None:
    return _record(ctx, session_id, task_id, TaskStatus.ACTIVE.value)


def checkpoint(ctx: CaptureContext, session_id: str, task_id: str, note: str) -> Task | None:
    return _record(ctx, session_id, task_id, "checkpoint", _clean(note, MAX_NOTE_CHARS, "checkpoint note"))


def finish(ctx: CaptureContext, session_id: str, task_id: str) -> Task | None:
    return _record(ctx, session_id, task_id, TaskStatus.DONE.value)


def abandon(ctx: CaptureContext, session_id: str, task_id: str, reason: str) -> Task | None:
    return _record(ctx, session_id, task_id, TaskStatus.ABANDONED.value, _clean(reason, MAX_NOTE_CHARS, "reason"))
