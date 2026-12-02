#!/usr/bin/env python3
"""PreToolUse: enforce Butler guardrails for Claude Code tool calls.

Reuses the existing `.agents/hooks/{macos,chrome}-guard.py` rule sets unchanged by adapting
Claude Code's payload shape (tool_name/tool_input) to theirs, then adds repo-wide rules:
secret-bearing writes, `.env` files, non-bun package managers, and destructive git/shell commands.

Only "deny" and "ask" are ever emitted; we never emit "allow", so normal permission prompts stay intact.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

from common import Payload, emit, intelligence_enabled, log, run, workspace

EVENT = "PreToolUse"
WRITE_TOOLS = frozenset({"Write", "Edit", "MultiEdit", "NotebookEdit"})
DOC_SUFFIXES = frozenset({".md", ".mdx", ".txt"})  # guards target code/config, not prose about it
ENV_FILE_RE = re.compile(r"(^|/)\.env(\.[^/]+)?$")
ENV_FILE_ALLOWED = (".env.example", ".env.sample", ".env.template")

DENY_COMMANDS: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"\brm\s+-[a-zA-Z]*r[a-zA-Z]*f?[a-zA-Z]*\s+(/|~|\$HOME)(\s|$)"), "Refusing recursive delete of / or home."),
    (
        re.compile(r"\bgit\s+push\b[^\n]*(--force\b|--force-with-lease\b|\s-f\b)[^\n]*\b(main|master)\b"),
        "Force-pushing main is forbidden (AGENTS.md §3: protect main).",
    ),
    (
        re.compile(r"(^|[\s;&|(])(npm\s+(i|install|ci|add|run|exec)\b|npx\s|yarn(\s|$)|pnpm\s)"),
        "This repo uses bun only: use `bun install`, `bun add`, `bun run <script>`, or `bunx`.",
    ),
)
ASK_COMMANDS: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"\bgit\s+push\b[^\n]*\b(main|master)\b"), "Pushing to main requires explicit user instruction."),
    (re.compile(r"\bgit\s+reset\s+--hard\b"), "git reset --hard discards work; confirm first."),
    (re.compile(r"\bgit\s+clean\s+-[a-zA-Z]*f"), "git clean -f deletes untracked files; confirm first."),
    (re.compile(r"\b(cat|less|head|tail|bat)\s+[^\n|;]*\.env\b(?!\.example)"), "Reading .env may expose secrets."),
)


def _decision(kind: str, reason: str) -> dict:
    return {"hookSpecificOutput": {"hookEventName": EVENT, "permissionDecision": kind, "permissionDecisionReason": reason}}


def _write_payload(tool: str, tool_input: dict) -> tuple[str, str]:
    path = str(tool_input.get("file_path") or tool_input.get("notebook_path") or "")
    if tool == "Write":
        text = tool_input.get("content")
    elif tool == "Edit":
        text = tool_input.get("new_string")
    elif tool == "MultiEdit":
        text = "\n".join(str(e.get("new_string", "")) for e in tool_input.get("edits") or [] if isinstance(e, dict))
    else:
        text = tool_input.get("new_source")
    return path, text if isinstance(text, str) else ""


def _platform_guards(path: str, text: str) -> tuple[str, str] | None:
    if Path(path).suffix.lower() in DOC_SUFFIXES:
        return None
    from common import load_agents_guard

    for filename, matcher in (("macos-guard.py", "is_macos_target"), ("chrome-guard.py", "is_chrome_target")):
        guard = load_agents_guard(filename)
        if guard is None or not getattr(guard, matcher)(path):
            continue
        decision, reason = guard.inspect_text(text, path)
        if decision != "allow" and reason:
            return decision, reason
    return None


def check_write(tool_input: dict, tool: str) -> tuple[str, str] | None:
    path, text = _write_payload(tool, tool_input)
    if ENV_FILE_RE.search(path) and not path.endswith(ENV_FILE_ALLOWED):
        return "deny", "[Butler guard] Do not write .env files; secrets belong in the macOS Keychain or local env."
    from butler_intelligence.ingestion.redaction import contains_secret

    if contains_secret(text):
        return "deny", "[Butler guard] Content looks like it contains a credential; use env vars or Keychain."
    return _platform_guards(path, text)


def check_command(command: str) -> tuple[str, str] | None:
    from common import load_agents_guard

    macos = load_agents_guard("macos-guard.py")
    deny = [*DENY_COMMANDS, *getattr(macos, "DENY_COMMAND_PATTERNS", [])]
    ask = [*ASK_COMMANDS, *getattr(macos, "ASK_COMMAND_PATTERNS", [])]
    for pattern, reason in deny:
        if pattern.search(command):
            return "deny", f"[Butler guard] {reason}"
    for pattern, reason in ask:
        if pattern.search(command):
            return "ask", f"[Butler guard] {reason}"
    return None


def _record(payload: Payload, reason: str) -> None:
    if not intelligence_enabled():
        return
    try:
        from butler_intelligence.application.capture_experience import (
            capture_guard_denial,
        )

        with workspace() as ws:
            capture_guard_denial(ws, payload, reason)
    except Exception as exc:  # noqa: BLE001 — recording is best-effort; the decision still stands
        log(f"could not record guard denial: {exc}")


def handle(payload: Payload) -> None:
    tool = str(payload.get("tool_name") or "")
    tool_input = payload.get("tool_input") or {}
    if not isinstance(tool_input, dict):
        return
    if tool in WRITE_TOOLS:
        verdict = check_write(tool_input, tool)
    elif tool == "Bash":
        verdict = check_command(str(tool_input.get("command") or ""))
    else:
        verdict = None
    if verdict is None:
        return
    kind, reason = verdict
    emit(_decision(kind, reason))
    if kind == "deny":
        _record(payload, reason)


if __name__ == "__main__":
    sys.exit(run(handle, needs_intelligence=False))
