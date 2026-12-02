#!/usr/bin/env python3
"""UserPromptSubmit: journal a redacted prompt summary and inject relevant approved knowledge.

Knowledge comes from the validated local snapshot; an invalid or missing snapshot injects nothing.
"""

from __future__ import annotations

import sys

from common import Payload, additional_context, hook_context, knowledge_snapshot, run

EVENT = "UserPromptSubmit"


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event
    from butler_intelligence.application.retrieve_context import context_from_snapshot

    ctx = hook_context()
    capture_hook_event(ctx, payload)
    prompt = str(payload.get("prompt") or "")
    if prompt.strip():
        additional_context(EVENT, context_from_snapshot(knowledge_snapshot(), ctx.config, prompt, ctx.clock()))


if __name__ == "__main__":
    sys.exit(run(handle))
