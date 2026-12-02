#!/usr/bin/env python3
"""SubagentStop: record that a subagent finished (agent type only; never its transcript)."""

from __future__ import annotations

import sys

from common import Payload, hook_context, run


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event

    capture_hook_event(hook_context(), payload)


if __name__ == "__main__":
    sys.exit(run(handle))
