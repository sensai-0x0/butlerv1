"""Postgres repository for task-state memory (migration 0006). Current state only; history is episodes."""

from __future__ import annotations

from collections.abc import Mapping
from datetime import datetime
from typing import Any

import psycopg

from ...domain.memory import Authority, Lifecycle, MemoryScope, MemoryType
from ...domain.task import Task, TaskStatus
from .records import record_params, with_record

COLUMNS = (
    "title",
    "session_id",
    "owner",
    "status",
    "parent_id",
    "blockers",
    "checkpoint",
    "created_at",
    "updated_at",
    "closed_at",
)
TASK_INSERT = with_record("butler_intel.tasks", COLUMNS)


def _task(row: Mapping[str, Any]) -> Task:
    return Task(
        id=row["id"],
        title=row["title"],
        session_id=row["session_id"],
        owner=row["owner"],
        status=TaskStatus(row["status"]),
        parent_id=row["parent_id"],
        blockers=tuple(row["blockers"]),
        checkpoint=row["checkpoint"],
        created_at=row["created_at"],
        updated_at=row["updated_at"],
        closed_at=row["closed_at"],
    )


class PgTasks:
    def __init__(self, conn: psycopg.Connection) -> None:
        self._conn = conn

    def get(self, task_id: str) -> Task | None:
        row = self._conn.execute("SELECT * FROM butler_intel.tasks WHERE id = %s", (task_id,)).fetchone()
        return _task(row) if row else None

    def upsert(self, task: Task) -> Task:
        """Insert a new task with its core record, or update the current state of an existing one."""
        parent = self.get(task.parent_id) if task.parent_id else None
        values = {
            "title": task.title,
            "session_id": task.session_id,
            "owner": task.owner,
            "status": task.status.value,
            "parent_id": parent.id if parent else None,  # an unknown parent is dropped, never invented
            "blockers": list(task.blockers),
            "checkpoint": task.checkpoint,
            "created_at": task.created_at,
            "updated_at": task.updated_at,
            "closed_at": task.closed_at,
        }
        if self.get(task.id) is None:
            record = record_params(
                task.id,
                MemoryType.TASK_STATE,
                MemoryScope.SESSION,
                Authority.OBSERVED,
                Lifecycle.RETAINED_30_DAYS,
                task.created_at,
            )
            self._conn.execute(TASK_INSERT, {**record, **values})
        else:
            assignments = ", ".join(f"{c} = %({c})s" for c in COLUMNS if c != "created_at")
            self._conn.execute(
                f"UPDATE butler_intel.tasks SET {assignments} WHERE id = %(id)s", {**values, "id": task.id}
            )
        return task

    def list(self, statuses: frozenset[TaskStatus] | None = None) -> list[Task]:
        wanted = None if statuses is None else sorted(s.value for s in statuses)
        rows = self._conn.execute(
            "SELECT * FROM butler_intel.tasks WHERE (%(s)s::text[] IS NULL OR status = ANY(%(s)s))"
            " ORDER BY updated_at DESC, id",
            {"s": wanted},
        ).fetchall()
        return [_task(r) for r in rows]

    def expire_closed_before(self, cutoff: datetime) -> int:
        cur = self._conn.execute(
            "DELETE FROM butler_intel.memory_records r USING butler_intel.tasks t"
            " WHERE t.record_id = r.id AND t.closed_at < %s",
            (cutoff,),
        )
        return cur.rowcount
