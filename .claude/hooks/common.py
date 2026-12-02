"""Shared plumbing for Butler's Claude Code hooks.

Contract every hook follows:
  * Fail open. A crash in a hook must never block the developer; errors go to stderr and exit 0.
    The only intentional blocks come from pre_tool_guard.py (deny/ask) and opt-in stop enforcement.
  * Capture metadata only, through butler_intelligence's redaction layer.
  * Respect kill switches: BUTLER_INTEL_DISABLED=1 turns off capture/retrieval (guards stay on);
    BUTLER_HOOKS_DISABLED=1 turns every hook into a no-op.
"""

from __future__ import annotations

import importlib.util
import json
import os
import sys
from collections.abc import Callable, Iterator
from contextlib import contextmanager
from pathlib import Path
from types import ModuleType
from typing import Any

HOOKS_DIR = Path(__file__).resolve().parent
REPO_ROOT = Path(os.environ.get("CLAUDE_PROJECT_DIR") or HOOKS_DIR.parent.parent).resolve()
INTEL_SRC = REPO_ROOT / "engineering-intelligence" / "src"
AGENTS_HOOKS = REPO_ROOT / ".agents" / "hooks"

ENV_HOOKS_DISABLED = "BUTLER_HOOKS_DISABLED"
ENV_INTEL_DISABLED = "BUTLER_INTEL_DISABLED"
MAX_STDIN_BYTES = 2_000_000

Payload = dict[str, Any]

if str(INTEL_SRC) not in sys.path:
    sys.path.insert(0, str(INTEL_SRC))


def _flag(name: str) -> bool:
    return os.environ.get(name, "").strip().lower() in {"1", "true", "yes", "on"}


def hooks_disabled() -> bool:
    return _flag(ENV_HOOKS_DISABLED)


def intelligence_enabled() -> bool:
    return not _flag(ENV_INTEL_DISABLED) and INTEL_SRC.is_dir()


def log(message: str) -> None:
    print(f"[butler-hook] {message}", file=sys.stderr)


def read_payload() -> Payload:
    raw = sys.stdin.read(MAX_STDIN_BYTES)
    if not raw.strip():
        return {}
    data = json.loads(raw)
    return data if isinstance(data, dict) else {}


def emit(obj: dict[str, Any]) -> None:
    print(json.dumps(obj))


def additional_context(event: str, text: str) -> None:
    if text:
        emit({"hookSpecificOutput": {"hookEventName": event, "additionalContext": text}})


@contextmanager
def workspace() -> Iterator[Any]:
    """Open the intelligence workspace for the current project (lazy import keeps guards fast)."""
    from butler_intelligence.application import open_workspace
    from butler_intelligence.config import load_config

    env = {**os.environ, "CLAUDE_PROJECT_DIR": str(REPO_ROOT)}
    ws = open_workspace(load_config(env=env))
    try:
        yield ws
    finally:
        ws.close()


def load_agents_guard(filename: str) -> ModuleType | None:
    """Import an existing `.agents/hooks/*.py` guard (hyphenated filenames) without modifying it."""
    path = AGENTS_HOOKS / filename
    if not path.is_file():
        return None
    spec = importlib.util.spec_from_file_location(f"butler_guard_{path.stem.replace('-', '_')}", path)
    if spec is None or spec.loader is None:
        return None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def run(handler: Callable[[Payload], None], needs_intelligence: bool = True) -> int:
    """Entry point wrapper: parse stdin, call handler, never raise."""
    if hooks_disabled() or (needs_intelligence and not intelligence_enabled()):
        return 0
    try:
        handler(read_payload())
    except Exception as exc:  # noqa: BLE001 — fail open by design; see module docstring
        log(f"{Path(sys.argv[0]).name}: {type(exc).__name__}: {exc}")
    return 0
