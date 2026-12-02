"""Runtime configuration resolved from environment variables with safe defaults."""

from __future__ import annotations

import os
from collections.abc import Mapping
from dataclasses import dataclass, field
from pathlib import Path

ENV_HOME = "BUTLER_INTEL_HOME"
ENV_DISABLED = "BUTLER_INTEL_DISABLED"
ENV_MAX_CONTEXT_CHARS = "BUTLER_INTEL_MAX_CONTEXT_CHARS"
ENV_TOP_K = "BUTLER_INTEL_TOP_K"
ENV_PROJECT_DIR = "CLAUDE_PROJECT_DIR"
# The only variable that selects the database. A generic DATABASE_URL is deliberately ignored so
# engineering memory can never be written into an application database by accident (ADR-0011).
ENV_DATABASE_URL = "BUTLER_INTEL_DATABASE_URL"

DEFAULT_DIRNAME = ".butler-intelligence"
JOURNAL_DIRNAME = "journal"
SNAPSHOT_FILENAME = "knowledge-snapshot.json"
WORKER_LOG_FILENAME = "worker.log"
CURRENT_SESSION_FILENAME = "current-session"
LEGACY_SQLITE_FILENAME = "intelligence.sqlite3"
DEFAULT_MAX_CONTEXT_CHARS = 2_000
DEFAULT_TOP_K = 5
MAX_CONTEXT_CHARS_CEILING = 8_000
MAX_TOP_K_CEILING = 20


@dataclass(frozen=True, slots=True)
class Config:
    project_root: Path
    home: Path
    enabled: bool
    max_context_chars: int
    top_k: int
    database_url: str = field(default="", repr=False)  # may carry a password; never print it

    @property
    def journal_dir(self) -> Path:
        return self.home / JOURNAL_DIRNAME

    @property
    def snapshot_path(self) -> Path:
        return self.home / SNAPSHOT_FILENAME

    @property
    def current_session_path(self) -> Path:
        return self.home / CURRENT_SESSION_FILENAME

    @property
    def worker_log_path(self) -> Path:
        return self.home / WORKER_LOG_FILENAME

    @property
    def legacy_sqlite_path(self) -> Path:
        return self.home / LEGACY_SQLITE_FILENAME

    @property
    def has_database(self) -> bool:
        return bool(self.database_url)


def _bounded_int(raw: str | None, default: int, ceiling: int) -> int:
    if raw is None or not raw.strip():
        return default
    try:
        value = int(raw)
    except ValueError:
        return default
    return max(1, min(value, ceiling))


def _truthy(raw: str | None) -> bool:
    return (raw or "").strip().lower() in {"1", "true", "yes", "on"}


def load_config(env: Mapping[str, str] | None = None, cwd: Path | None = None) -> Config:
    source = os.environ if env is None else env
    root = Path(source.get(ENV_PROJECT_DIR) or (cwd or Path.cwd())).resolve()
    home_raw = source.get(ENV_HOME)
    home = Path(home_raw).expanduser().resolve() if home_raw else root / DEFAULT_DIRNAME
    return Config(
        project_root=root,
        home=home,
        enabled=not _truthy(source.get(ENV_DISABLED)),
        max_context_chars=_bounded_int(
            source.get(ENV_MAX_CONTEXT_CHARS), DEFAULT_MAX_CONTEXT_CHARS, MAX_CONTEXT_CHARS_CEILING
        ),
        top_k=_bounded_int(source.get(ENV_TOP_K), DEFAULT_TOP_K, MAX_TOP_K_CEILING),
        database_url=(source.get(ENV_DATABASE_URL) or "").strip(),
    )
