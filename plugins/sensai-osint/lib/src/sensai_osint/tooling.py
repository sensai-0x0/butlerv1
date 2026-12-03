"""Tool inventory and install-on-first-use. Nothing is installed without the person's confirmation, and the
exact command is shown first. Installed versions are recorded so every run's provenance names its version.
"""

from __future__ import annotations

import shutil
import subprocess
from collections.abc import Callable
from dataclasses import dataclass

from sensai_osint.adapters import AnyAdapter, is_http, specs
from sensai_osint.authn import Approver


@dataclass(frozen=True)
class ToolStatus:
    name: str
    installed: bool
    path: str | None
    version: str | None
    install_command: list[str] | None
    activity: str
    summary: str


def _version(path: str, args: tuple[str, ...]) -> str | None:
    if not args:
        return None
    try:
        proc = subprocess.run([path, *args], capture_output=True, text=True, timeout=20, check=False)
    except (OSError, subprocess.TimeoutExpired):
        return None
    text = (proc.stdout or proc.stderr).strip().splitlines()
    return text[0][:120] if text else None


def inventory(registry: dict[str, AnyAdapter], which: Callable[[str], str | None] = shutil.which) -> list[ToolStatus]:
    statuses = []
    for spec in specs(registry):
        if is_http(registry[spec.name]):
            statuses.append(ToolStatus(spec.name, True, None, "https", None, spec.activity.value, spec.summary))
            continue
        path = which(spec.binary or "")
        version = _version(path, spec.version_args) if path else None
        statuses.append(ToolStatus(spec.name, path is not None, path, version, spec.install.command(),
                                   spec.activity.value, spec.summary))
    return statuses


def install(name: str, registry: dict[str, AnyAdapter], approver: Approver,
            run: Callable[..., subprocess.CompletedProcess] = subprocess.run) -> str:
    spec = registry[name].spec
    command = spec.install.command()
    if command is None:
        raise ValueError(f"{name} needs no install ({spec.install.manager})")
    if shutil.which(command[0]) is None:
        raise FileNotFoundError(f"{command[0]} is not available to install {name}")
    confirmed = approver.confirm(f"Install {name} with: {' '.join(command)}")
    if confirmed is None:
        raise PermissionError("the person did not confirm the install")
    proc = run(command, capture_output=True, text=True, check=False, timeout=1800)
    if proc.returncode != 0:
        raise RuntimeError(f"install failed: {(proc.stderr or proc.stdout).strip()[-400:]}")
    return confirmed
