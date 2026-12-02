"""Process hardening applied at runtime start-up (P3.6). Runs before any file or socket is opened.

- Close every inherited file descriptor except stdin, stdout and stderr.
- No core dumps: a crash must never write keys or conversation content to disk.
- Private umask, so anything the runtime might create is owner-only.
- A modest open-file cap.
"""

from __future__ import annotations

import os
import resource
from dataclasses import dataclass

MAX_OPEN_FILES = 256
_FD_SCAN_LIMIT = 4096


@dataclass(frozen=True)
class HardeningReport:
    closed_fds: int
    core_limit: int
    nofile_limit: int
    umask: int


def _set_limit(kind: int, wanted: int) -> int:
    soft, hard = resource.getrlimit(kind)
    target = wanted if hard == resource.RLIM_INFINITY else min(wanted, hard)
    if soft == resource.RLIM_INFINITY or soft > target:
        resource.setrlimit(kind, (target, hard))
    return resource.getrlimit(kind)[0]


def close_inherited_fds(keep: tuple[int, ...] = (0, 1, 2)) -> int:
    soft, _ = resource.getrlimit(resource.RLIMIT_NOFILE)
    upper = _FD_SCAN_LIMIT if soft == resource.RLIM_INFINITY else min(soft, _FD_SCAN_LIMIT)
    closed = 0
    for fd in range(3, upper):
        if fd in keep:
            continue
        try:
            os.close(fd)
            closed += 1
        except OSError:
            continue
    return closed


def harden_process() -> HardeningReport:
    closed = close_inherited_fds()
    core = _set_limit(resource.RLIMIT_CORE, 0)
    nofile = _set_limit(resource.RLIMIT_NOFILE, MAX_OPEN_FILES)
    os.umask(0o077)
    return HardeningReport(closed_fds=closed, core_limit=core, nofile_limit=nofile, umask=0o077)
