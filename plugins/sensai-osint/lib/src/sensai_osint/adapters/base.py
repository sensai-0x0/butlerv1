"""The adapter contract: one tool, what it consumes and produces, how risky it is, how to install it, how to run
it and how to turn its output into typed findings and links.
"""

from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path
from typing import Literal, Protocol

from sensai_osint.models import Activity, DataCategory, EntityRef, EntityType, ParseResult
from sensai_osint.policy import ToolProfile


@dataclass(frozen=True)
class InstallRecipe:
    manager: Literal["system", "brew", "pipx", "http"]
    package: str = ""

    def command(self) -> list[str] | None:
        """The exact install command shown to the person before anything is installed."""
        match self.manager:
            case "brew":
                return ["brew", "install", self.package]
            case "pipx":
                return ["pipx", "install", self.package]
            case _:
                return None


@dataclass(frozen=True)
class ToolSpec:
    name: str
    binary: str | None  # None for tools that run in-process over HTTPS
    activity: Activity
    consumes: frozenset[EntityType]
    produces: frozenset[EntityType]
    reveals: frozenset[DataCategory]
    install: InstallRecipe
    version_args: tuple[str, ...] = ("--version",)
    timeout_s: float = 180.0
    read_files: tuple[str, ...] = ()
    priority: int = 50  # lower runs first: cheap, passive, high-yield tools lead
    summary: str = ""
    needs_secret: str | None = None  # Keychain account name, e.g. "shodan"

    @property
    def profile(self) -> ToolProfile:
        return ToolProfile(name=self.name, activity=self.activity, reveals=self.reveals)


@dataclass(frozen=True)
class Invocation:
    argv: list[str]
    read_files: tuple[str, ...] = ()
    prepare_downloads: dict[str, str] = field(default_factory=dict)  # filename → URL to fetch into the workdir first


class Adapter(Protocol):
    spec: ToolSpec

    def invocation(self, entity: EntityRef, workdir: Path) -> Invocation: ...

    def parse(self, entity: EntityRef, stdout: str, files: dict[str, str]) -> ParseResult: ...


class HttpAdapter(Protocol):
    """Adapters that run in-process over HTTPS (no binary to sandbox)."""

    spec: ToolSpec

    def fetch(self, entity: EntityRef, secret: str | None) -> ParseResult: ...


def ref(kind: EntityType, value: str) -> EntityRef | None:
    """Build an EntityRef, or None when the tool produced something that isn't a valid value of that type."""
    try:
        return EntityRef(type=kind, value=value)
    except ValueError:
        return None
