#!/usr/bin/env python3
"""PostToolUse: record tool outcome metadata (tool, repo-relative path, command verb, pass/fail).

Test commands additionally yield a TEST_RESULT parsed from their output; the output itself is discarded.
"""

from __future__ import annotations

import sys

from common import Payload, hook_context, run


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event

    capture_hook_event(hook_context(), payload)


if __name__ == "__main__":
    sys.exit(run(handle))
