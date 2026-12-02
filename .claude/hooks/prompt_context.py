#!/usr/bin/env python3
"""UserPromptSubmit: journal a redacted prompt summary and inject context from two loops.

Fast loop: this session's own decisions (from the journal), so the model stays consistent or
reverses explicitly. Session loop: relevant approved knowledge from the validated snapshot; an
invalid or missing snapshot injects nothing.
"""

from __future__ import annotations

import sys

from common import Payload, additional_context, hook_context, knowledge_snapshot, run

EVENT = "UserPromptSubmit"
DECISION_SHARE = 0.4  # of BUTLER_INTEL_MAX_CONTEXT_CHARS; knowledge gets the rest


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event
    from butler_intelligence.application.record_decision import session_decisions
    from butler_intelligence.application.retrieve_context import context_from_snapshot
    from butler_intelligence.retrieval.decision_context import build_decision_context

    ctx = hook_context()
    captured = capture_hook_event(ctx, payload)
    prompt = str(payload.get("prompt") or "")
    budget = ctx.config.max_context_chars
    session = captured[0].session_id if captured else str(payload.get("session_id") or "")
    decisions = build_decision_context(
        session_decisions(ctx.experiences, session) if session else [], int(budget * DECISION_SHARE)
    )
    remaining = budget - len(decisions) - 2  # the blank line between blocks
    knowledge = (
        context_from_snapshot(knowledge_snapshot(), ctx.config, prompt, ctx.clock(), max_chars=remaining)
        if prompt.strip()
        else ""
    )
    additional_context(EVENT, "\n\n".join(part for part in (decisions, knowledge) if part))


if __name__ == "__main__":
    sys.exit(run(handle))
