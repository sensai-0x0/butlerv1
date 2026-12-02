#!/usr/bin/env python3
"""PreCompact: journal the event, then checkpoint the session in the background.

The detached worker flushes this session's journal to Postgres and records a reflection
without proposing candidates (the session is still running).
"""

from __future__ import annotations

import sys

from common import Payload, hook_context, run, spawn_flush


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event

    captured = capture_hook_event(hook_context(), payload)
    if captured:
        spawn_flush("--session", captured[0].session_id, "--checkpoint")


if __name__ == "__main__":
    sys.exit(run(handle))
