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

from common import Payload, emit, hook_context, intelligence_enabled, log, run

EVENT = "PreToolUse"
WRITE_TOOLS = frozenset({"Write", "Edit", "MultiEdit", "NotebookEdit"})
DOC_SUFFIXES = frozenset({".md", ".mdx", ".txt"})  # guards target code/config, not prose about it
ENV_FILE_RE = re.compile(r"(^|/)\.env(\.[^/]+)?$")
# Templates (`.env.example`, `.env.<env>.example`, …) carry key names only; mirrors .gitignore.
ENV_TEMPLATE_RE = re.compile(r"(^|/)\.env(\.[A-Za-z0-9_-]+)?\.(example|sample|template)$")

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
# Knowledge decisions are human-only. Agents may run them only when the human accepts Claude
# Code's permission prompt for that call; the CLI records the OS account as the reviewer.
DECISION_RE = re.compile(
    r"(butler-intel|-m\s+butler_intelligence)(\s+--?[\w-]+)*\s+(approve|reject|retire)\b"
    r"|\bapprove_knowledge\b|\bsupersede_knowledge\b[^\n]*\bretire\b"
)
DECISION_REASON = (
    "[Butler guard] Approving, rejecting or retiring knowledge is a human decision. "
    "Accept only if you, the human reviewer, asked for this."
)
# The engineering memory store: the home folder (journal, knowledge snapshot, legacy SQLite) and
# the PostgreSQL schema. Only butler-intel writes it; the snapshot is injected as approved knowledge.
STORE_HOME_RE = re.compile(r"(^|[/\s'\"=])\.butler-intelligence(/|\s|$|['\"])|\bintelligence\.sqlite3")
STORE_DB_RE = re.compile(r"\bBUTLER_INTEL_DATABASE_URL\b|\bbutler_intel\.")
DB_CLIENT_RE = re.compile(r"\b(sqlite3|psql|psycopg2?|pg_restore)\b")
MUTATOR_RE = re.compile(r">|\b(rm|mv|cp|tee|truncate|dd|ln|install|rsync)\b|\bsed\s+-i\b")
STORE_REASON = "[Butler guard] The engineering memory store is read and written only through butler-intel."

# Branch workflow (.agents/hooks/branch_policy.py). Agents may not switch off the git hooks that enforce it.
REPO_ROOT_DEFAULT = Path(__file__).resolve().parent.parent.parent
LEADING_CD_RE = re.compile(r"^\s*cd\s+('[^']+'|\"[^\"]+\"|\S+)\s*&&")
GIT_DASH_C_RE = re.compile(r"\bgit\s+-C\s+('[^']+'|\"[^\"]+\"|\S+)")
GIT_COMMIT_RE = re.compile(r"\bgit\s+(?:-C\s+\S+\s+)?commit\b")
HOOK_BYPASS_COMMANDS: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"\bgit\b[^\n]*\s--no-verify\b"), "Agents may not skip the git hooks (--no-verify)."),
    (re.compile(r"\bgit\s+(?:-C\s+\S+\s+)?commit\b[^\n|;&]*\s-n\b"), "Agents may not skip the git hooks (-n)."),
    (re.compile(r"\bBUTLER_BRANCH_POLICY\s*="), "The branch policy switch is for people only."),
    (re.compile(r"\bcore\.hooksPath\b"), "Agents may not change which git hooks run (core.hooksPath)."),
)
# Bypass checks look at what a command runs, not at prose it carries (commit messages, echo text).
HEREDOC_BODY_RE = re.compile(r"<<-?\s*(['\"]?)(\w+)\1[^\n]*\n.*?\n\s*\2\s*(?=\n|$)", re.S)
QUOTED_RE = re.compile(r"'[^']*'|\"(?:[^\"\\]|\\.)*\"")
EXECUTED_QUOTE_PREFIX_RE = re.compile(r"(?:\s-c|\beval)\s*$")  # bash -c "…", git -c '…', eval "…" run their text


def _executable_text(command: str) -> str:
    """The command with heredoc bodies and quoted prose removed; quoted code (-c, eval) is kept."""
    without_heredocs = HEREDOC_BODY_RE.sub("<<HEREDOC", command)

    def keep_if_code(match: re.Match[str]) -> str:
        before = without_heredocs[: match.start()]
        return match.group(0)[1:-1] if EXECUTED_QUOTE_PREFIX_RE.search(before) else "''"

    return QUOTED_RE.sub(keep_if_code, without_heredocs)


def _configured_store() -> tuple[str, str]:
    """(home, database URL) from the same config the CLI uses; empty strings when unavailable."""
    try:
        from butler_intelligence.config import load_config

        config = load_config()
        return str(config.home), config.database_url
    except Exception:  # noqa: BLE001 - fall back to the default-location patterns
        return "", ""


def _names_store_home(text: str, home: str) -> bool:
    return bool(STORE_HOME_RE.search(text)) or (bool(home) and home in text)


def _touches_store(command: str) -> bool:
    home, url = _configured_store()
    names_db = bool(STORE_DB_RE.search(command)) or (bool(url) and url in command)
    if DB_CLIENT_RE.search(command) and (names_db or _names_store_home(command, home)):
        return True
    return bool(MUTATOR_RE.search(command)) and _names_store_home(command, home)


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
    if _names_store_home(path, _configured_store()[0]):
        return "deny", STORE_REASON
    if ENV_FILE_RE.search(path) and not ENV_TEMPLATE_RE.search(path):
        return "deny", "[Butler guard] Do not write .env files; secrets belong in the macOS Keychain or local env."
    branch_reason = _branch_edit_reason(path)
    if branch_reason:
        return "deny", f"[Butler guard] {branch_reason}"
    from butler_intelligence.ingestion.redaction import contains_secret

    if contains_secret(text):
        return "deny", "[Butler guard] Content looks like it contains a credential; use env vars or Keychain."
    return _platform_guards(path, text)


def _branch_policy():
    from common import load_agents_guard

    return load_agents_guard("branch_policy.py")


def _existing_dir(path: str) -> Path:
    candidate = Path(path).expanduser()
    candidate = candidate if candidate.is_absolute() else Path.cwd() / candidate
    for parent in (candidate, *candidate.parents):
        if parent.is_dir():
            return parent
    return Path("/")


def _branch_edit_reason(path: str) -> str | None:
    """Agents work on a branch or worktree: no edits while develop or main is checked out."""
    policy = _branch_policy()
    if policy is None or not path:
        return None
    return policy.agent_edit_verdict(policy.run_git(_existing_dir(path)), path)


def _command_dir(command: str, cwd: str | None) -> Path:
    """Where a command's git runs: a leading `cd X &&`, else `git -C X`, else the session cwd."""
    match = LEADING_CD_RE.match(command) or GIT_DASH_C_RE.search(command)
    target = match.group(1).strip("'\"") if match else (cwd or str(REPO_ROOT_DEFAULT))
    return _existing_dir(target)


def _commit_verdict(command: str, cwd: str | None) -> tuple[str, str] | None:
    policy = _branch_policy()
    if policy is None or not GIT_COMMIT_RE.search(command):
        return None
    verdict = policy.agent_commit_verdict(policy.run_git(_command_dir(command, cwd)))
    return None if verdict is None else (verdict[0], f"[Butler guard] {verdict[1]}")


def check_command(command: str, cwd: str | None = None) -> tuple[str, str] | None:
    from common import load_agents_guard

    if _touches_store(command):
        return "deny", STORE_REASON
    executable = _executable_text(command)
    for pattern, reason in HOOK_BYPASS_COMMANDS:
        if pattern.search(executable):
            return "deny", f"[Butler guard] {reason}"
    commit_verdict = _commit_verdict(command, cwd)
    if commit_verdict is not None:
        return commit_verdict
    if DECISION_RE.search(command):
        return "ask", DECISION_REASON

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

        capture_guard_denial(hook_context(), payload, reason)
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
        verdict = check_command(str(tool_input.get("command") or ""), cwd=str(payload.get("cwd") or "") or None)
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
