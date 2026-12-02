#!/usr/bin/env python3
"""SubagentStop: record that a subagent finished (agent type only; never its transcript)."""

from __future__ import annotations

import sys

from common import Payload, run, workspace


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event

    with workspace() as ws:
        capture_hook_event(ws, payload)


if __name__ == "__main__":
    sys.exit(run(handle))
