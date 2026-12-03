"""Shape-only diagnostics on stderr. Stdout is reserved for protocol frames.

Only allow-listed keys are emitted, and values must be scalars: no prompts, completions,
context snippets, tool arguments, or credentials can be logged through this module.
"""

from __future__ import annotations

import json
import logging
import sys
from typing import Any

ALLOWED_KEYS = frozenset({
    "method", "request_id", "frame_id", "profile", "provider", "model", "code", "error_class",
    "latency_ms", "input_tokens", "output_tokens", "bytes", "count", "version", "attempt", "reason",
})
_LOGGER_NAME = "butler_runtime"
# Level names shared with config/schema.json (`logging.runtime`); Butler for Mac passes one as --log-level.
LEVELS: dict[str, int] = {
    "debug": logging.DEBUG, "info": logging.INFO, "warning": logging.WARNING, "error": logging.ERROR,
}


def level_from_name(name: str) -> int:
    try:
        return LEVELS[name]
    except KeyError:
        raise ValueError(f"unknown log level: {name!r}") from None


def configure(level: int = logging.INFO) -> logging.Logger:
    logger = logging.getLogger(_LOGGER_NAME)
    if not logger.handlers:
        handler = logging.StreamHandler(sys.stderr)
        handler.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(message)s"))
        logger.addHandler(handler)
    logger.setLevel(level)
    logger.propagate = False
    return logger


def _is_safe_scalar(value: Any) -> bool:
    return value is None or isinstance(value, bool | int | float) or (isinstance(value, str) and len(value) <= 64)


def shape(event: str, **fields: Any) -> str:
    """Render an event with allow-listed scalar fields only."""
    safe = {k: v for k, v in sorted(fields.items()) if k in ALLOWED_KEYS and _is_safe_scalar(v)}
    return json.dumps({"event": event, **safe}, separators=(",", ":"))


def log(event: str, level: int = logging.INFO, **fields: Any) -> None:
    logging.getLogger(_LOGGER_NAME).log(level, shape(event, **fields))
