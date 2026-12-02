"""Working memory: one append-only JSONL journal per session, on the developer's machine.

Hooks write here (stdlib-only, no network, well under the hook time budget). The flush worker
moves journals into Postgres (the episodic tier) and deletes a journal once its session has
ended and been flushed. If Postgres is down nothing is lost: the journal waits for the next flush.
Journals past the retention window are deleted whether or not they were flushed.
"""

from __future__ import annotations

import fcntl
import hashlib
import json
import os
import re
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

from ..domain.experience import Experience, ExperienceKind
from .codec import CodecError, experience_from_json, experience_to_json

DIR_MODE = 0o700
FILE_MODE = 0o600
MAX_JOURNAL_BYTES = 4_000_000  # working memory is bounded; capture stops past this
SAFE_NAME_RE = re.compile(r"^[A-Za-z0-9_-]{1,100}$")
SUFFIX = ".jsonl"


@dataclass(frozen=True, slots=True)
class JournalInfo:
    session_id: str
    path: Path
    modified_at: float
    ended: bool


def _file_name(session_id: str) -> str:
    if SAFE_NAME_RE.match(session_id):
        return session_id + SUFFIX
    return "h-" + hashlib.sha256(session_id.encode("utf-8")).hexdigest()[:32] + SUFFIX


class SessionJournal:
    """Implements `ports.ExperienceSink` over local files."""

    def __init__(self, directory: Path, max_bytes: int = MAX_JOURNAL_BYTES) -> None:
        self._dir = directory
        self._max_bytes = max_bytes

    @property
    def directory(self) -> Path:
        return self._dir

    def _ensure_dir(self) -> None:
        self._dir.mkdir(parents=True, exist_ok=True)
        os.chmod(self._dir, DIR_MODE)

    def path_for(self, session_id: str) -> Path:
        return self._dir / _file_name(session_id)

    def add(self, experience: Experience) -> Experience:
        self._ensure_dir()
        line = (json.dumps(experience_to_json(experience), separators=(",", ":")) + "\n").encode("utf-8")
        fd = os.open(self.path_for(experience.session_id), os.O_WRONLY | os.O_APPEND | os.O_CREAT, FILE_MODE)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            if os.fstat(fd).st_size + len(line) <= self._max_bytes:
                os.write(fd, line)
        finally:
            os.close(fd)  # closing releases the lock
        return experience

    def _read(self, path: Path) -> list[Experience]:
        try:
            raw = path.read_text(encoding="utf-8")
        except FileNotFoundError:
            return []
        out: list[Experience] = []
        for line in raw.splitlines():
            if not line.strip():
                continue
            try:
                out.append(experience_from_json(json.loads(line)))
            except (json.JSONDecodeError, CodecError):
                continue  # a torn or tampered line is dropped, never trusted
        return out

    def for_session(self, session_id: str) -> list[Experience]:
        return [e for e in self._read(self.path_for(session_id)) if e.session_id == session_id]

    def journals(self) -> list[JournalInfo]:
        if not self._dir.is_dir():
            return []
        infos: list[JournalInfo] = []
        for path in sorted(self._dir.glob("*" + SUFFIX)):
            exps = self._read(path)
            if not exps:
                continue
            infos.append(
                JournalInfo(
                    session_id=exps[0].session_id,
                    path=path,
                    modified_at=path.stat().st_mtime,
                    ended=any(e.kind is ExperienceKind.SESSION_END for e in exps),
                )
            )
        return infos

    def remove(self, session_id: str) -> None:
        self.path_for(session_id).unlink(missing_ok=True)

    def prune_before(self, cutoff: datetime) -> int:
        """Delete journals untouched since `cutoff`, flushed or not (privacy bound on working memory)."""
        if not self._dir.is_dir():
            return 0
        removed = 0
        for path in self._dir.glob("*" + SUFFIX):
            if path.stat().st_mtime < cutoff.timestamp():
                path.unlink(missing_ok=True)
                removed += 1
        return removed
