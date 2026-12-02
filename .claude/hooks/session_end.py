#!/usr/bin/env python3
"""SessionEnd: reflect on the session and file knowledge *candidates* for later human review."""

from __future__ import annotations

import sys

from common import Payload, log, run, workspace


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event
    from butler_intelligence.application.reflect_session import reflect

    with workspace() as ws:
        captured = capture_hook_event(ws, payload)
        if not captured:
            return
        reflection = reflect(ws, captured[0].session_id)
    if reflection.candidate_ids:
        log(f"{len(reflection.candidate_ids)} knowledge candidate(s) proposed for review.")


if __name__ == "__main__":
    sys.exit(run(handle))
