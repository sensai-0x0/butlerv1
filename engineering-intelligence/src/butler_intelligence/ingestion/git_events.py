"""Read recent commits (subject + touched areas only) as Experiences."""

from __future__ import annotations

import subprocess
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from pathlib import Path

from ..domain._common import freeze_attributes
from ..domain.experience import Experience, ExperienceKind
from .redaction import redact

SOURCE = "git"
FIELD_SEP = "\x1f"
RECORD_SEP = "\x1e"
GIT_TIMEOUT_S = 10
MAX_AREAS = 8

Runner = Callable[[Sequence[str], Path], str]


@dataclass(frozen=True, slots=True)
class Commit:
    sha: str
    subject: str
    areas: tuple[str, ...]


def run_git(args: Sequence[str], cwd: Path) -> str:
    proc = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, timeout=GIT_TIMEOUT_S, check=True)
    return proc.stdout


def _areas(paths: Sequence[str]) -> tuple[str, ...]:
    """Collapse file paths into top-level areas, e.g. core/chrome, .agents/skills."""
    areas: dict[str, None] = {}
    for p in paths:
        parts = [x for x in p.split("/") if x]
        if parts:
            areas.setdefault("/".join(parts[:2]) if len(parts) > 1 else parts[0], None)
    return tuple(list(areas)[:MAX_AREAS])


def parse_log(raw: str) -> list[Commit]:
    commits: list[Commit] = []
    for record in raw.split(RECORD_SEP):
        record = record.strip("\n")
        if not record.strip():
            continue
        header, _, files = record.partition("\n")
        sha, _, subject = header.partition(FIELD_SEP)
        if not sha:
            continue
        paths = [line.strip() for line in files.splitlines() if line.strip()]
        commits.append(Commit(sha=sha.strip()[:12], subject=subject.strip(), areas=_areas(paths)))
    return commits


def recent_commits(root: Path, limit: int = 20, runner: Runner = run_git) -> list[Commit]:
    raw = runner(["log", f"-n{limit}", f"--format={RECORD_SEP}%H{FIELD_SEP}%s", "--name-only", "--no-renames"], root)
    return parse_log(raw)


def to_experience(commit: Commit, session_id: str) -> Experience:
    return Experience(
        session_id=session_id,
        kind=ExperienceKind.GIT_EVENT,
        summary=redact(commit.subject, max_chars=200),
        source=SOURCE,
        attributes=freeze_attributes({"sha": commit.sha, "areas": ",".join(commit.areas) or None}),
    )
