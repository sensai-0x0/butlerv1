"""Shape-only diagnostics on stderr (docs/observability.md, phase O1). Stdout is reserved for protocol frames.

Reuses the runtime's allow-list and rendering (`butler_runtime.diagnostics.shape`), so Butler.app's
`RuntimeLogForwarder` can validate both sidecars with one rule set. Content never passes through here: only
allow-listed keys with scalar values (strings up to 64 characters) are written.
"""

from __future__ import annotations

import logging
import sys
from typing import Any, TextIO

from butler_runtime.diagnostics import shape

FORMAT = "%(asctime)s %(levelname)s %(message)s"
_LOGGER_NAME = "butler_supervisor"


def configure(level: int = logging.INFO, stream: TextIO | None = None) -> logging.Logger:
    """(Re)attach one stderr handler. Calling it again replaces the handler instead of adding a second."""
    logger = logging.getLogger(_LOGGER_NAME)
    for handler in list(logger.handlers):
        logger.removeHandler(handler)
    handler = logging.StreamHandler(stream if stream is not None else sys.stderr)
    handler.setFormatter(logging.Formatter(FORMAT))
    logger.addHandler(handler)
    logger.setLevel(level)
    logger.propagate = False
    return logger


def log(event: str, level: int = logging.INFO, **fields: Any) -> None:
    logging.getLogger(_LOGGER_NAME).log(level, shape(event, **fields))
