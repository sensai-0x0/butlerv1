"""Runtime configuration resolved from environment variables with safe defaults."""

from __future__ import annotations

import os
from collections.abc import Mapping
from dataclasses import dataclass
from pathlib import Path

ENV_HOME = "BUTLER_INTEL_HOME"
ENV_DISABLED = "BUTLER_INTEL_DISABLED"
ENV_MAX_CONTEXT_CHARS = "BUTLER_INTEL_MAX_CONTEXT_CHARS"
ENV_TOP_K = "BUTLER_INTEL_TOP_K"
ENV_PROJECT_DIR = "CLAUDE_PROJECT_DIR"

DEFAULT_DIRNAME = ".butler-intelligence"
DB_FILENAME = "intelligence.sqlite3"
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

    @property
    def db_path(self) -> Path:
        return self.home / DB_FILENAME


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
    )
