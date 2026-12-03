#!/usr/bin/env python3
"""SessionStart: journal the session, bound working memory, inject standing approved knowledge.

Also starts the background flush worker, which recovers journals left by crashed sessions,
prunes expired experiences, and refreshes the snapshot with knowledge other people approved.
"""

from __future__ import annotations

import sys
from datetime import timedelta

from common import Payload, additional_context, hook_context, knowledge_snapshot, run, spawn_flush

EVENT = "SessionStart"
TASK_CONTEXT_CHARS = 800  # unfinished work to resume; kept apart from the knowledge budget


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event
    from butler_intelligence.application.record_decision import set_current_session
    from butler_intelligence.application.retrieve_context import context_from_snapshot
    from butler_intelligence.governance.policy import EXPERIENCE_RETENTION_DAYS
    from butler_intelligence.retrieval.task_context import build_task_context

    ctx = hook_context()
    capture_hook_event(ctx, payload)
    # Fast loop: `butler-intel decide` files decisions under this session without being told its id.
    set_current_session(ctx.config, str(payload.get("session_id") or ""))
    # Working memory is bounded even when no database is configured to flush it.
    ctx.experiences.prune_before(ctx.clock() - timedelta(days=EXPERIENCE_RETENTION_DAYS))
    spawn_flush()
    snapshot = knowledge_snapshot()
    context = context_from_snapshot(snapshot, ctx.config, "", ctx.clock())
    pending = snapshot.pending_candidates
    notice = (
        f"{pending} knowledge candidate(s) await human review "
        "(`/butler-memory-curation` or `butler-intel candidates`). Do not approve them yourself."
        if pending
        else ""
    )
    tasks = build_task_context(snapshot.open_tasks, TASK_CONTEXT_CHARS) if snapshot.ok else ""
    additional_context(EVENT, "\n\n".join(part for part in (tasks, context, notice) if part))


if __name__ == "__main__":
    sys.exit(run(handle))
