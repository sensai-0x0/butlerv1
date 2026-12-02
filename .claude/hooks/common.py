"""Shared plumbing for Butler's Claude Code hooks.

Contract every hook follows:
  * Fail open. A crash in a hook must never block the developer; errors go to stderr and exit 0.
    The only intentional blocks come from pre_tool_guard.py (deny/ask) and opt-in stop enforcement.
  * Capture metadata only, through butler_intelligence's redaction layer.
  * Stay stdlib-only and offline. Hooks write the local session journal (working memory) and
    read the validated knowledge snapshot. Postgres is reached only by the detached
    `butler-intel flush` worker, so a slow or absent database never delays the developer.
  * Respect kill switches: BUTLER_INTEL_DISABLED=1 turns off capture/retrieval (guards stay on);
    BUTLER_HOOKS_DISABLED=1 turns every hook into a no-op.
"""

from __future__ import annotations

import importlib.util
import json
import os
import shutil
import subprocess
import sys
from collections.abc import Callable
from pathlib import Path
from types import ModuleType
from typing import Any

HOOKS_DIR = Path(__file__).resolve().parent
REPO_ROOT = Path(os.environ.get("CLAUDE_PROJECT_DIR") or HOOKS_DIR.parent.parent).resolve()
INTEL_DIR = REPO_ROOT / "engineering-intelligence"
INTEL_SRC = INTEL_DIR / "src"
AGENTS_HOOKS = REPO_ROOT / ".agents" / "hooks"

ENV_HOOKS_DISABLED = "BUTLER_HOOKS_DISABLED"
ENV_INTEL_DISABLED = "BUTLER_INTEL_DISABLED"
MAX_STDIN_BYTES = 2_000_000
WORKER_LOG_MAX_BYTES = 1_000_000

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


def config() -> Any:
    from butler_intelligence.config import load_config

    return load_config(env={**os.environ, "CLAUDE_PROJECT_DIR": str(REPO_ROOT)})


def hook_context() -> Any:
    """Capture context backed by the local session journal (never the database)."""
    from butler_intelligence.application import HookContext
    from butler_intelligence.storage.journal import SessionJournal

    cfg = config()
    return HookContext(config=cfg, experiences=SessionJournal(cfg.journal_dir))


def knowledge_snapshot() -> Any:
    from butler_intelligence.storage.snapshot import load_snapshot

    return load_snapshot(config().snapshot_path)


def _worker_log(path: Path) -> int:
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() and path.stat().st_size > WORKER_LOG_MAX_BYTES:
        path.unlink()
    return os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT, 0o600)


def spawn_flush(*args: str) -> bool:
    """Start `butler-intel flush` detached and return at once. False when it cannot run."""
    cfg = config()
    uv = shutil.which("uv")
    if not cfg.has_database or uv is None:
        log("flush skipped: set BUTLER_INTEL_DATABASE_URL and install uv; the journal is kept until then.")
        return False
    log_fd = _worker_log(cfg.worker_log_path)
    try:
        subprocess.Popen(  # fixed argv, no shell
            [uv, "run", "--quiet", "--project", str(INTEL_DIR), "butler-intel", "flush", *args],
            cwd=str(INTEL_DIR),
            env={**os.environ, "CLAUDE_PROJECT_DIR": str(REPO_ROOT)},
            stdin=subprocess.DEVNULL,
            stdout=log_fd,
            stderr=log_fd,
            start_new_session=True,
            close_fds=True,
        )
    finally:
        os.close(log_fd)
    return True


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
