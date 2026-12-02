"""Read developer-supplied secrets from owner-only files (never argv, never env)."""

from __future__ import annotations

import os
import stat
from pathlib import Path


def read_secret_file(path: Path) -> str:
    """Return the stripped file contents. The file must be owned by you and not group/world readable."""
    info = path.stat()
    if not stat.S_ISREG(info.st_mode):
        raise PermissionError(f"{path} must be a regular file")
    if stat.S_IMODE(info.st_mode) & 0o077:
        raise PermissionError(f"{path} must not be readable by group or others (chmod 600)")
    if info.st_uid != os.getuid():
        raise PermissionError(f"{path} must be owned by the current user")
    value = path.read_text(encoding="utf-8").strip()
    if not value:
        raise ValueError(f"{path} is empty")
    return value
