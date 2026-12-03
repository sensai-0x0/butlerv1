#!/usr/bin/env python3
"""PreToolUse (Bash): the ethics hook. Grey-area commands are paused for the person ("ask"); the engine enforces
hard limits itself, so this hook never needs to allow anything it can't see. Standard library only.

Asks when a command would:
- run an OSINT tool directly instead of through sensai-osint (no case, no scope, no screening, no provenance);
- allow a paused step or keep a held finding (the person's decision, not the agent's);
- open a person investigation, run an active probe, or delete a case.
"""

from __future__ import annotations

import json
import re
import shlex
import sys
from pathlib import Path

DIRECT_TOOLS = {"nmap", "masscan", "maigret", "sherlock", "holehe", "theHarvester", "theharvester", "amass",
                "subfinder", "dnstwist", "phoneinfoga", "ghunt", "spiderfoot", "recon-ng", "shodan"}
ACTIVE_TOOLS = {"nmap"}
PERSON_SUBJECTS = {"private_person", "public_figure", "self"}


def ask(reason: str) -> None:
    print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "ask",
                                             "permissionDecisionReason": f"[sensai-osint ethics] {reason}"}}))
    sys.exit(0)


def words(command: str) -> list[list[str]]:
    """Split a shell command into simple commands (on ;, &&, ||, |) and tokenise each."""
    parts = re.split(r"\s*(?:;|&&|\|\||\|)\s*", command)
    out = []
    for part in parts:
        try:
            out.append(shlex.split(part))
        except ValueError:
            out.append(part.split())
    return [p for p in out if p]


def program(tokens: list[str]) -> str:
    skip = {"sudo", "env", "nohup", "time", "exec", "uv", "uvx", "pipx", "run", "python", "python3", "-m"}
    for token in tokens:
        if "=" in token and not token.startswith("-"):
            continue
        if token in skip or token.startswith("--"):
            continue
        return Path(token).name
    return ""


def check_engine(tokens: list[str]) -> None:
    args = tokens[tokens.index(next(t for t in tokens if Path(t).name == "sensai-osint")) + 1:]
    if not args:
        return
    command = args[0]
    if command == "decide" and "--allow" in args:
        ask("This would ALLOW a paused step. Only the person may make that call; read its reasons first "
            "(`sensai-osint pauses <case>`). Touch ID will also be required.")
    if command == "hold" and "--keep" in args:
        ask("This would KEEP a finding the screen held back (e.g. a home address or a personal contact).")
    if command == "case" and len(args) >= 2 and args[1] == "delete":
        ask("This deletes an investigation and all of its data permanently.")
    if command == "case" and len(args) >= 3 and args[1] == "open":
        try:  # the hook runs on whatever python3 is on PATH (3.9 has no tomllib), so read the two keys directly
            text = Path(args[2]).read_text(encoding="utf-8")
        except OSError:
            return
        subject = re.search(r'^\s*subject_kind\s*=\s*"([a-z_]+)"', text, re.M)
        basis = re.search(r'^\s*basis\s*=\s*"([a-z_]+)"', text, re.M)
        if subject and subject.group(1) in PERSON_SUBJECTS:
            ask(f"This opens an investigation of a person ({subject.group(1)}, basis "
                f"{basis.group(1) if basis else 'missing'}). Confirm the purpose and evidence are right.")
    if command == "step" and len(args) >= 4:
        if args[2] in ACTIVE_TOOLS:
            ask(f"{args[2]} actively probes {args[3]}. It must be inside the case's authorised scope.")
        if args[3].split(":", 1)[0] in {"person", "phone", "email", "username"}:
            ask("This runs a step directly on a person identifier; check it belongs to the case's subject.")


def main() -> None:
    try:
        event = json.load(sys.stdin)
    except json.JSONDecodeError:
        return
    command = str((event.get("tool_input") or {}).get("command", ""))
    for tokens in words(command):
        name = program(tokens)
        if any(Path(t).name == "sensai-osint" for t in tokens):
            check_engine(tokens)
        elif name in DIRECT_TOOLS:
            kind = "an active probe" if name in ACTIVE_TOOLS else "an OSINT tool"
            ask(f"`{name}` is {kind} run outside sensai-osint: no case, no scope check, no ethics screening, no "
                "provenance. Prefer `sensai-osint step <case> <tool> <type:value>`.")


if __name__ == "__main__":
    main()
