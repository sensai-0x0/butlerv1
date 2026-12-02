#!/usr/bin/env python3
"""PreCompact: snapshot a reflection before context is summarized (no candidates proposed here)."""

from __future__ import annotations

import sys

from common import Payload, run, workspace


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event
    from butler_intelligence.application.reflect_session import reflect

    with workspace() as ws:
        captured = capture_hook_event(ws, payload)
        if captured:
            reflect(ws, captured[0].session_id, propose_candidates=False)


if __name__ == "__main__":
    sys.exit(run(handle))
