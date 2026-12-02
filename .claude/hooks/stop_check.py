#!/usr/bin/env python3
"""Stop: remind (or, if opted in, require) verification after edits to guarded areas.

Default is advisory: a `systemMessage` naming the areas edited since the last test run.
Set BUTLER_STOP_ENFORCE=1 to block the stop once until a test run is recorded.
Never blocks twice in a row (`stop_hook_active`) so it cannot loop.
"""

from __future__ import annotations

import os
import sys

from common import Payload, emit, run, workspace

ENV_ENFORCE = "BUTLER_STOP_ENFORCE"
VERIFY_HINTS: dict[str, str] = {
    "core/chrome/": "cd core/chrome/workflow-mirror && bun run lint && bun run typecheck && bun run test",
    "core/macos/": "python3 .agents/skills/butler-macos-dev/scripts/verify_macos.py --run-tests",
    "shared/schemas/": "python3 .agents/skills/butler-contracts/scripts/check_contracts.py",
    ".agents/": "python3 .agents/skills/butler-verify-gate/scripts/run_gate.py",
    "engineering-intelligence/": "cd engineering-intelligence && uv run --group dev pytest --cov",
}


def unverified_areas(experiences: list) -> list[str]:
    """Guarded areas with a successful edit after the most recent test run in this session."""
    areas: dict[str, None] = {}
    for exp in experiences:
        if exp.kind.value == "test_result" or exp.attr("is_test") == "true":
            areas.clear()
            continue
        path = exp.attr("path")
        if exp.kind.value != "tool_use" or exp.attr("tool") not in {"Write", "Edit", "MultiEdit"} or not path:
            continue
        for prefix in VERIFY_HINTS:
            if path.startswith(prefix):
                areas.setdefault(prefix, None)
    return list(areas)


def handle(payload: Payload) -> None:
    from butler_intelligence.application.capture_experience import capture_hook_event

    with workspace() as ws:
        captured = capture_hook_event(ws, payload)
        session = captured[0].session_id if captured else str(payload.get("session_id") or "")
        areas = unverified_areas(ws.experiences.for_session(session)) if session else []
    if not areas:
        return
    hints = "; ".join(f"{a} → `{VERIFY_HINTS[a]}`" for a in areas)
    message = f"Butler: edits in {', '.join(areas)} have no test run since. Verify: {hints}"
    enforce = os.environ.get(ENV_ENFORCE, "").strip() == "1"
    if enforce and not payload.get("stop_hook_active"):
        emit({"decision": "block", "reason": message})
    else:
        emit({"systemMessage": message})


if __name__ == "__main__":
    sys.exit(run(handle))
