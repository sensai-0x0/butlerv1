#!/usr/bin/env python3
"""UserPromptSubmit: record a redacted prompt summary and inject relevant approved knowledge."""

from __future__ import annotations

import sys

from common import Payload, additional_context, run, workspace

EVENT = "UserPromptSubmit"


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event
    from butler_intelligence.application.retrieve_context import context_for

    prompt = str(payload.get("prompt") or "")
    with workspace() as ws:
        capture_hook_event(ws, payload)
        context = context_for(ws, query=prompt) if prompt.strip() else ""
    additional_context(EVENT, context)


if __name__ == "__main__":
    sys.exit(run(handle))
