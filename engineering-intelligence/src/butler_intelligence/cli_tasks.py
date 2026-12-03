"""`butler-intel task …` and `butler-intel tasks`: task-state memory, journal only (no database needed).

The flush worker moves these events into PostgreSQL; unfinished tasks come back at the next session start.
"""

from __future__ import annotations

import argparse
from collections.abc import Callable
from typing import Any

from .application import HookContext
from .application.record_decision import current_session
from .application.track_task import TaskError, abandon, block, checkpoint, finish, resume, session_tasks, start
from .domain._common import iso
from .domain.task import Task

Emit = Callable[[object, bool], None]


def _row(t: Task | None, task_id: str = "") -> dict[str, Any]:
    if t is None:  # a task from an earlier session: the event is recorded and validated on flush
        return {"id": task_id, "status": "recorded", "note": "task from an earlier session; applied on flush"}
    return {
        "id": t.id,
        "title": t.title,
        "status": t.status.value,
        "owner": t.owner,
        "parent_id": t.parent_id,
        "blockers": list(t.blockers),
        "checkpoint": t.checkpoint,
        "updated_at": iso(t.updated_at),
    }


def cmd_task(ctx: HookContext, args: argparse.Namespace, emit: Emit) -> int:
    session = args.session or current_session(ctx.config)
    if args.action == "start":
        task: Task | None = start(ctx, session, args.title, owner=args.owner or "", parent_id=args.parent)
        emit(_row(task), args.json)
        return 0
    moves = {
        "block": lambda: block(ctx, session, args.id, args.reason or ""),
        "resume": lambda: resume(ctx, session, args.id),
        "checkpoint": lambda: checkpoint(ctx, session, args.id, args.note or ""),
        "done": lambda: finish(ctx, session, args.id),
        "abandon": lambda: abandon(ctx, session, args.id, args.reason or ""),
    }
    emit(_row(moves[args.action](), args.id), args.json)
    return 0


def cmd_tasks(ctx: HookContext, args: argparse.Namespace, emit: Emit) -> int:
    session = args.session or current_session(ctx.config)
    emit([_row(t) for t in session_tasks(ctx.experiences, session)], args.json)
    return 0


def register(sub: argparse._SubParsersAction) -> None:  # type: ignore[type-arg]
    group = sub.add_parser("task", help="task-state memory: start, block, resume, checkpoint, done, abandon")
    actions = group.add_subparsers(dest="action", required=True)
    p = actions.add_parser("start", help="start a task (or a subtask with --parent)")
    p.add_argument("title")
    p.add_argument("--owner", help="the agent doing it, e.g. agent:db")
    p.add_argument("--parent", help="parent task id for a subtask")
    for name, extra in (
        ("block", "--reason"),
        ("resume", None),
        ("checkpoint", "--note"),
        ("done", None),
        ("abandon", "--reason"),
    ):
        p = actions.add_parser(name, help=f"{name} a task")
        p.add_argument("id")
        if extra:
            p.add_argument(extra, required=True)
    for parser in (group, *actions.choices.values()):
        parser.add_argument("--session", help="defaults to the live Claude Code session")
    group.set_defaults(local_handler=cmd_task)
    p = sub.add_parser("tasks", help="this session's tasks")
    p.add_argument("--session", help="defaults to the live Claude Code session")
    p.set_defaults(local_handler=cmd_tasks)


__all__ = ["TaskError", "register"]
