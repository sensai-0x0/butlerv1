"""Phase 5: task-state memory — tracked locally, persisted by the flush worker, resumable, never permanent."""

from __future__ import annotations

from pathlib import Path

import pytest

from butler_intelligence.application import HookContext, Workspace
from butler_intelligence.application.capture_experience import capture_hook_event
from butler_intelligence.application.flush_journal import flush
from butler_intelligence.application.track_task import (
    TaskError,
    abandon,
    block,
    checkpoint,
    finish,
    resume,
    session_tasks,
    start,
)
from butler_intelligence.config import load_config
from butler_intelligence.domain.task import TaskStatus, can_move
from butler_intelligence.storage.journal import SessionJournal
from butler_intelligence.storage.snapshot import load_snapshot

S1, S2 = "sess-t1", "sess-t2"


def _ctx(config, clock) -> HookContext:
    return HookContext(config=config, experiences=SessionJournal(config.journal_dir), clock=clock)


@pytest.fixture
def ctx(tmp_path: Path, clock) -> HookContext:
    return _ctx(load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path)}), clock)


def _end(ctx: HookContext, session: str) -> None:
    capture_hook_event(ctx, {"hook_event_name": "SessionEnd", "session_id": session, "reason": "exit"})


def test_transitions() -> None:
    T = TaskStatus
    assert can_move(T.ACTIVE, T.BLOCKED) and can_move(T.BLOCKED, T.ACTIVE) and can_move(T.INTERRUPTED, T.ACTIVE)
    assert not can_move(T.DONE, T.ACTIVE) and not can_move(T.ABANDONED, T.ACTIVE)


def test_tracking_in_the_session_journal(ctx: HookContext, clock) -> None:
    parent = start(ctx, S1, "Migrate engineering memory", owner="agent:main")
    child = start(ctx, S1, "Write migration 0006", owner="agent:db", parent_id=parent.id)
    clock.advance(minutes=5)
    block(ctx, S1, child.id, "Waiting for the schema review")
    checkpoint(ctx, S1, parent.id, "Phases 1-4 merged; 0006 drafted")
    resume(ctx, S1, child.id)
    finish(ctx, S1, child.id)
    tasks = {t.id: t for t in session_tasks(ctx.experiences, S1)}
    assert tasks[child.id].status is TaskStatus.DONE and tasks[child.id].parent_id == parent.id
    assert tasks[parent.id].checkpoint == "Phases 1-4 merged; 0006 drafted"
    assert tasks[child.id].blockers == ()  # resuming clears the current blockers
    with pytest.raises(TaskError, match="cannot move"):
        resume(ctx, S1, child.id)
    with pytest.raises(TaskError, match="title"):
        start(ctx, S1, " ")
    with pytest.raises(TaskError, match="reason"):
        abandon(ctx, S1, parent.id, "")


def test_flush_persists_interrupts_and_resumes_across_sessions(ws: Workspace, clock) -> None:
    ctx = _ctx(ws.config, clock)
    task = start(ctx, S1, "Implement Phase 5", owner="agent:main")
    checkpoint(ctx, S1, task.id, "Tests written")
    _end(ctx, S1)
    flush(ws, SessionJournal(ws.config.journal_dir))
    saved = ws.store.tasks.get(task.id)
    assert saved.status is TaskStatus.INTERRUPTED and saved.checkpoint == "Tests written"
    produced = {(x.source_ref, x.relation.value) for x in ws.store.links.for_ref(task.id)}
    assert (task.id, "produced") in produced
    snapshot = load_snapshot(ws.config.snapshot_path)
    assert [t.id for t in snapshot.open_tasks] == [task.id]

    clock.advance(hours=2)
    resume(ctx, S2, task.id)  # a later session picks it up again
    finish(ctx, S2, task.id)
    _end(ctx, S2)
    flush(ws, SessionJournal(ws.config.journal_dir))
    assert ws.store.tasks.get(task.id).status is TaskStatus.DONE
    assert load_snapshot(ws.config.snapshot_path).open_tasks == ()


def test_stale_tasks_are_abandoned_and_finished_ones_expire(ws: Workspace, clock) -> None:
    ctx = _ctx(ws.config, clock)
    stale = start(ctx, S1, "Half-finished spike")
    done = start(ctx, S1, "Small fix")
    finish(ctx, S1, done.id)
    _end(ctx, S1)
    flush(ws, SessionJournal(ws.config.journal_dir))
    clock.advance(days=15)
    flush(ws, SessionJournal(ws.config.journal_dir))
    assert ws.store.tasks.get(stale.id).status is TaskStatus.ABANDONED  # never silently kept forever
    clock.advance(days=31)
    flush(ws, SessionJournal(ws.config.journal_dir))
    assert ws.store.tasks.get(done.id) is None and ws.store.tasks.get(stale.id) is None


def test_unknown_task_updates_are_ignored_by_the_flush(ws: Workspace, clock) -> None:
    ctx = _ctx(ws.config, clock)
    resume(ctx, S1, "task_0123456789abcdef")  # an id from nowhere: recorded locally, dropped on flush
    _end(ctx, S1)
    flush(ws, SessionJournal(ws.config.journal_dir))
    assert ws.store.tasks.list() == []
    with pytest.raises(TaskError, match="task id"):
        resume(ctx, S1, "../etc")
