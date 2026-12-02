#!/usr/bin/env python3
"""SessionEnd: journal the end marker and hand the session to the background flush worker.

The worker moves the journal into Postgres, reflects, files knowledge *candidates* for human
review, deletes the journal, and refreshes the knowledge snapshot. This hook never waits for it.
"""

from __future__ import annotations

import sys

from common import Payload, hook_context, log, run, spawn_flush


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event

    captured = capture_hook_event(hook_context(), payload)
    if captured and spawn_flush("--session", captured[0].session_id):
        log("session handed to the flush worker; candidates (if any) appear in `butler-intel candidates`.")


if __name__ == "__main__":
    sys.exit(run(handle))
