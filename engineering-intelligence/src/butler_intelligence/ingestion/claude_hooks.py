"""Translate Claude Code hook payloads into redacted Experiences.

Captures metadata only: event, tool name, repo-relative path, command verb, outcome.
Never stores file contents, diffs, tool output, or full prompts.
"""

from __future__ import annotations

from collections.abc import Mapping
from pathlib import Path
from typing import Any

from ..domain._common import freeze_attributes
from ..domain.experience import MAX_SUMMARY_CHARS, Experience, ExperienceKind
from .redaction import redact, relativize
from .test_results import looks_like_test_command

SOURCE = "claude-code"
PROMPT_SUMMARY_CHARS = 160
COMMAND_SUMMARY_CHARS = 120
UNKNOWN_SESSION = "unknown-session"

EVENT_KINDS: dict[str, ExperienceKind] = {
    "SessionStart": ExperienceKind.SESSION_START,
    "UserPromptSubmit": ExperienceKind.PROMPT,
    "PreCompact": ExperienceKind.COMPACT,
    "SubagentStop": ExperienceKind.SUBAGENT_STOP,
    "Stop": ExperienceKind.STOP,
    "SessionEnd": ExperienceKind.SESSION_END,
}

PATH_KEYS = ("file_path", "notebook_path", "path")


def _session(payload: Mapping[str, Any]) -> str:
    return str(payload.get("session_id") or UNKNOWN_SESSION)


def tool_target(tool_input: Mapping[str, Any], root: Path) -> str:
    for key in PATH_KEYS:
        value = tool_input.get(key)
        if isinstance(value, str) and value:
            return relativize(value, root)
    return ""


def command_summary(tool_input: Mapping[str, Any]) -> str:
    command = tool_input.get("command")
    return redact(command, max_chars=COMMAND_SUMMARY_CHARS) if isinstance(command, str) else ""


def _tool_failed(response: Any) -> bool:
    if not isinstance(response, Mapping):
        return False
    if response.get("success") is False or response.get("interrupted") is True:
        return True
    code = response.get("exit_code", response.get("exitCode"))
    return isinstance(code, int) and code != 0


def from_tool_event(payload: Mapping[str, Any], root: Path) -> Experience:
    tool = str(payload.get("tool_name") or "unknown")
    tool_input = payload.get("tool_input") or {}
    if not isinstance(tool_input, Mapping):
        tool_input = {}
    target = tool_target(tool_input, root)
    command = command_summary(tool_input)
    failed = _tool_failed(payload.get("tool_response"))
    kind = ExperienceKind.TOOL_FAILURE if failed else ExperienceKind.TOOL_USE
    detail = target or command
    summary = redact(f"{tool} {detail}".strip(), max_chars=MAX_SUMMARY_CHARS)
    return Experience(
        session_id=_session(payload),
        kind=kind,
        summary=summary,
        source=SOURCE,
        attributes=freeze_attributes(
            {
                "tool": tool,
                "path": target or None,
                "command": command or None,
                "is_test": "true" if command and looks_like_test_command(command) else None,
                "outcome": "failed" if failed else "ok",
            }
        ),
    )


def from_guard_denial(payload: Mapping[str, Any], reason: str, root: Path) -> Experience:
    base = from_tool_event(payload, root)
    return Experience(
        session_id=base.session_id,
        kind=ExperienceKind.GUARD_DENIAL,
        summary=redact(reason, max_chars=MAX_SUMMARY_CHARS),
        source=SOURCE,
        attributes=base.attributes,
    )


def from_lifecycle_event(payload: Mapping[str, Any]) -> Experience | None:
    event = str(payload.get("hook_event_name") or "")
    kind = EVENT_KINDS.get(event)
    if kind is None:
        return None
    attrs: dict[str, object] = {
        "source": payload.get("source"),
        "trigger": payload.get("trigger"),
        "reason": payload.get("reason"),
        "agent_type": payload.get("agent_type"),
    }
    summary = event
    if kind is ExperienceKind.PROMPT:
        summary = redact(str(payload.get("prompt") or ""), max_chars=PROMPT_SUMMARY_CHARS) or event
    return Experience(
        session_id=_session(payload),
        kind=kind,
        summary=summary,
        source=SOURCE,
        attributes=freeze_attributes(attrs),
    )
