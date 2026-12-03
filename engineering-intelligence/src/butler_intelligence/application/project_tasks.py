"""Fold journal task events into task-state memory (Phase 5), and keep it temporary.

Idempotent: an event already applied is recognised by its `produced` link (task → event episode), so a
checkpoint flush followed by the final flush never replays a move twice.
"""

from __future__ import annotations

from collections.abc import Sequence
from dataclasses import replace
from datetime import timedelta

from ..domain.experience import Experience, ExperienceKind
from ..domain.link import LinkRelation
from ..domain.task import TaskStatus, fold_tasks
from . import Workspace
from .memory_links import link

STALE_AFTER_DAYS = 14  # an interrupted task nobody resumed for this long is abandoned


def _applied(ws: Workspace, task_id: str) -> set[str]:
    return {
        x.target_ref
        for x in ws.store.links.for_ref(task_id)
        if x.relation is LinkRelation.PRODUCED and x.source_ref == task_id
    }


def project_session_tasks(ws: Workspace, experiences: Sequence[Experience], session_ended: bool) -> int:
    """Apply this session's task events; unfinished tasks of an ended session become interrupted."""
    events = [e for e in experiences if e.kind is ExperienceKind.TASK]
    task_ids = list(dict.fromkeys(e.attr("task_id") for e in events))
    known = {t.id: t for t in (ws.store.tasks.get(tid) for tid in task_ids) if t is not None}
    applied = set().union(*(_applied(ws, tid) for tid in known)) if known else set()
    folded = fold_tasks([e for e in events if e.id not in applied], known)
    changed = 0
    with ws.store.transaction():
        for task_id in task_ids:
            task = folded.get(task_id)
            if task is None:
                continue  # never started anywhere we know of: dropped
            if session_ended and task.status in (TaskStatus.ACTIVE, TaskStatus.BLOCKED):
                task = replace(task, status=TaskStatus.INTERRUPTED)
            ws.store.tasks.upsert(task)
            for event_id in task.event_ids:
                link(ws, task.id, event_id, LinkRelation.PRODUCED)
            changed += 1
    return changed


def maintain_tasks(ws: Workspace, retention_days: int) -> tuple[int, int]:
    """Abandon stale interrupted tasks; expire finished ones. Returns (abandoned, expired)."""
    now = ws.clock()
    abandoned = 0
    with ws.store.transaction():
        for task in ws.store.tasks.list(frozenset({TaskStatus.INTERRUPTED})):
            if task.updated_at < now - timedelta(days=STALE_AFTER_DAYS):
                ws.store.tasks.upsert(replace(task, status=TaskStatus.ABANDONED, closed_at=now, updated_at=now))
                abandoned += 1
        expired = ws.store.tasks.expire_closed_before(now - timedelta(days=retention_days))
    return abandoned, expired
