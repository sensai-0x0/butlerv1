"""Run one tool invocation in a macOS sandbox: no shell, scrubbed environment, writes only to a private working
directory, no access to keychains, SSH keys or browser data, a hard timeout and an output cap.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Protocol

MAX_OUTPUT_BYTES = 10 * 1024 * 1024
SANDBOX_EXEC = "/usr/bin/sandbox-exec"
_HOME = str(Path.home())
_PRIVATE_READS = [f"{_HOME}/Library/Keychains", f"{_HOME}/.ssh", f"{_HOME}/.gnupg", f"{_HOME}/.aws",
                  f"{_HOME}/Library/Application Support/Google", f"{_HOME}/Library/Safari",
                  f"{_HOME}/Library/Messages", f"{_HOME}/Library/Mail", f"{_HOME}/Library/Cookies"]


@dataclass(frozen=True)
class RunResult:
    returncode: int
    stdout: str
    stderr: str
    duration_s: float
    timed_out: bool = False
    files: dict[str, str] | None = None  # output files the adapter asked for, read back from the working dir


class Runner(Protocol):
    def run(self, argv: list[str], *, timeout_s: float, workdir: Path, read_files: tuple[str, ...] = ()) -> RunResult:
        ...


def profile(workdir: Path) -> str:
    """Seatbelt profile: allow by default (tools need the network and their own installs), deny writes outside the
    working dir and temp, deny reads of private stores."""
    deny_reads = " ".join(f'(subpath "{p}")' for p in _PRIVATE_READS)
    return (
        "(version 1)(allow default)"
        "(deny file-write*)"
        f'(allow file-write* (subpath "{workdir}") (subpath "/private/var/folders") (subpath "/private/tmp")'
        ' (literal "/dev/null") (literal "/dev/stdout") (literal "/dev/stderr") (literal "/dev/tty"))'
        f"(deny file-read* {deny_reads})"
    )


def _environment(workdir: Path) -> dict[str, str]:
    return {"PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:" + str(Path.home() / ".local/bin"),
            "HOME": str(workdir), "LANG": "en_US.UTF-8", "TMPDIR": str(workdir), "NO_COLOR": "1"}


class SandboxRunner:
    """Production runner. Falls back to running without Seatbelt only when explicitly allowed (tests on CI)."""

    def __init__(self, use_sandbox: bool = True) -> None:
        self.use_sandbox = use_sandbox and Path(SANDBOX_EXEC).exists()

    def run(self, argv: list[str], *, timeout_s: float, workdir: Path, read_files: tuple[str, ...] = ()) -> RunResult:
        if not argv or ("/" in argv[0] and not Path(argv[0]).is_absolute()):
            raise ValueError("argv[0] must be a program name or an absolute path")
        resolved = argv[0] if Path(argv[0]).is_absolute() else shutil.which(argv[0], path=_environment(workdir)["PATH"])
        if resolved is None:
            raise FileNotFoundError(argv[0])
        command = [resolved, *argv[1:]]
        if self.use_sandbox:
            command = [SANDBOX_EXEC, "-p", profile(workdir.resolve()), *command]
        started = time.monotonic()
        try:
            proc = subprocess.run(command, cwd=workdir, env=_environment(workdir), capture_output=True,
                                  timeout=timeout_s, check=False, stdin=subprocess.DEVNULL)
        except subprocess.TimeoutExpired as expired:
            return RunResult(-9, _cap(expired.stdout), _cap(expired.stderr), time.monotonic() - started, True)
        files = {name: (workdir / name).read_text(encoding="utf-8", errors="replace")[:MAX_OUTPUT_BYTES]
                 for name in read_files if (workdir / name).is_file()}
        return RunResult(proc.returncode, _cap(proc.stdout), _cap(proc.stderr), time.monotonic() - started,
                         files=files)


def _cap(data: bytes | str | None) -> str:
    if data is None:
        return ""
    text = data.decode("utf-8", errors="replace") if isinstance(data, bytes) else data
    return text[:MAX_OUTPUT_BYTES]


def private_workdir() -> Path:
    path = Path(tempfile.mkdtemp(prefix="sensai-osint-"))
    os.chmod(path, 0o700)
    return path
