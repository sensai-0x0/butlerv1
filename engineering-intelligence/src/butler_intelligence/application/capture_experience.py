"""Use case: persist redacted experiences from hooks, tests, and git.

Capture works against any `CaptureContext`: hooks pass a `HookContext` backed by the local
session journal (working memory); the CLI passes a `Workspace` backed by Postgres.
"""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import replace
from datetime import timedelta
from typing import Any

from ..domain.experience import Experience, ExperienceKind
from ..governance.policy import EXPERIENCE_RETENTION_DAYS
from ..ingestion import claude_hooks, test_results
from . import CaptureContext, Workspace

TOOL_EVENTS = frozenset({"PostToolUse", "PostToolUseFailure"})
SUITE_WORDS = 3
MAX_OUTPUT_SCAN_CHARS = 20_000


def capture(ws: CaptureContext, experience: Experience) -> Experience:
    stamped = replace(experience, occurred_at=ws.clock())
    return ws.experiences.add(stamped)


def _tool_output(payload: Mapping[str, Any]) -> str:
    response = payload.get("tool_response")
    if isinstance(response, Mapping):
        parts = [response.get("stdout"), response.get("stderr"), response.get("output")]
        text = "\n".join(p for p in parts if isinstance(p, str))
    else:
        text = response if isinstance(response, str) else ""
    return text[-MAX_OUTPUT_SCAN_CHARS:]


def _test_result(ws: CaptureContext, payload: Mapping[str, Any], tool: Experience) -> Experience | None:
    """Derive a TEST_RESULT from a test command's output. Output is parsed, never stored."""
    command = tool.attr("command")
    if tool.attr("is_test") != "true" or not command:
        return None
    summary = test_results.parse_summary_line(_tool_output(payload), " ".join(command.split()[:SUITE_WORDS]))
    if summary is None:
        return None
    if tool.kind is ExperienceKind.TOOL_FAILURE and not summary.failed:
        summary = replace(summary, failed=1)
    return capture(ws, test_results.to_experience(summary, tool.session_id))


def capture_hook_event(ws: CaptureContext, payload: Mapping[str, Any]) -> list[Experience]:
    event = str(payload.get("hook_event_name") or "")
    if event in TOOL_EVENTS:
        experience = claude_hooks.from_tool_event(payload, ws.config.project_root)
        if event == "PostToolUseFailure":
            experience = replace(experience, kind=ExperienceKind.TOOL_FAILURE)
        captured = [capture(ws, experience)]
        derived = _test_result(ws, payload, experience)
        return [*captured, derived] if derived else captured
    lifecycle = claude_hooks.from_lifecycle_event(payload)
    return [capture(ws, lifecycle)] if lifecycle else []


def capture_guard_denial(ws: CaptureContext, payload: Mapping[str, Any], reason: str) -> Experience:
    return capture(ws, claude_hooks.from_guard_denial(payload, reason, ws.config.project_root))


def prune(ws: Workspace, retention_days: int = EXPERIENCE_RETENTION_DAYS) -> int:
    return ws.experiences.prune_before(ws.clock() - timedelta(days=retention_days))
