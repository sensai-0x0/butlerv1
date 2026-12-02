#!/usr/bin/env python3
"""SessionStart: record the session, prune expired experiences, inject standing approved knowledge."""

from __future__ import annotations

import sys

from common import Payload, additional_context, run, workspace

EVENT = "SessionStart"


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import (
        capture_hook_event,
        prune,
    )
    from butler_intelligence.application.retrieve_context import context_for

    with workspace() as ws:
        capture_hook_event(ws, payload)
        prune(ws)
        context = context_for(ws, query="")
        pending = len(ws.candidates.list())
    notice = (
        f"{pending} knowledge candidate(s) await human review "
        "(`/butler-memory-curation` or `butler-intel candidates`). Do not approve them yourself."
        if pending
        else ""
    )
    additional_context(EVENT, "\n\n".join(part for part in (context, notice) if part))


if __name__ == "__main__":
    sys.exit(run(handle))
