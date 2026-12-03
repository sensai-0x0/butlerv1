"""Normative memory sources (butlers-memory.md, type 4): ADRs and rule files, mirrored read-only.

The files are the source of truth and change only through reviewed commits. The register in the
database is a searchable, linkable mirror: knowledge *about* the rules, not their enforcement.
"""

from __future__ import annotations

import hashlib
import re
from dataclasses import dataclass
from datetime import date
from enum import StrEnum
from pathlib import PurePosixPath

from .memory import Authority

ADR_TITLE_RE = re.compile(r"^#\s*ADR-(\d{4}):\s*(.+?)\s*$", re.M)
STATUS_RE = re.compile(r"^-\s*\*\*Status:\*\*\s*([A-Za-z]+)", re.M)
DATE_RE = re.compile(r"^-\s*\*\*Date:\*\*\s*(\d{4}-\d{2}-\d{2})", re.M)
SUPERSEDES_RE = re.compile(r"^-\s*\*\*Supersedes:\*\*\s*(.+)$", re.M)
ADR_NUMBER_RE = re.compile(r"ADR-(\d{4})")
HEADING_RE = re.compile(r"^#\s+(.+?)\s*$", re.M)
FRONTMATTER_RE = re.compile(r"\A---\n(.*?)\n---\n", re.S)
PATH_ITEM_RE = re.compile(r'^\s+-\s+"([^"]+)"\s*$', re.M)
MAX_TITLE_CHARS = 200


class NormKind(StrEnum):
    ADR = "adr"
    RULE = "rule"


class NormStatus(StrEnum):
    PROPOSED = "proposed"
    ACCEPTED = "accepted"
    REJECTED = "rejected"
    DEPRECATED = "deprecated"
    SUPERSEDED = "superseded"
    IN_FORCE = "in_force"  # a rule file that exists
    REMOVED = "removed"  # the file no longer exists; kept as history


_AUTHORITY = {
    NormStatus.PROPOSED: Authority.PROVISIONAL,
    NormStatus.ACCEPTED: Authority.APPROVED,
    NormStatus.REJECTED: Authority.REJECTED,
    NormStatus.DEPRECATED: Authority.RETIRED,
    NormStatus.SUPERSEDED: Authority.SUPERSEDED,
    NormStatus.IN_FORCE: Authority.APPROVED,
    NormStatus.REMOVED: Authority.RETIRED,
}


def authority_of(status: NormStatus) -> Authority:
    return _AUTHORITY[status]


@dataclass(frozen=True, slots=True)
class NormSource:
    id: str
    kind: NormKind
    title: str
    path: str  # repo-relative
    status: NormStatus
    content_hash: str
    number: int | None = None
    scope: tuple[str, ...] = ()
    decided_on: date | None = None
    supersedes_numbers: tuple[int, ...] = ()


def _hash(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def parse_adr(path: str, text: str) -> NormSource:
    title = ADR_TITLE_RE.search(text)
    if title is None:
        raise ValueError(f"{path}: not an ADR (no '# ADR-NNNN: title' heading)")
    raw_status = STATUS_RE.search(text)
    try:
        status = NormStatus(raw_status.group(1).lower()) if raw_status else NormStatus.PROPOSED
    except ValueError:
        status = NormStatus.PROPOSED
    decided = DATE_RE.search(text)
    supersedes = SUPERSEDES_RE.search(text)
    return NormSource(
        id=f"adr:{PurePosixPath(path).stem}",
        kind=NormKind.ADR,
        title=title.group(2)[:MAX_TITLE_CHARS],
        path=path,
        status=status,
        content_hash=_hash(text),
        number=int(title.group(1)),
        decided_on=date.fromisoformat(decided.group(1)) if decided else None,
        supersedes_numbers=tuple(int(n) for n in ADR_NUMBER_RE.findall(supersedes.group(1))) if supersedes else (),
    )


def parse_rule(path: str, text: str) -> NormSource:
    frontmatter = FRONTMATTER_RE.match(text)
    body = text[frontmatter.end() :] if frontmatter else text
    heading = HEADING_RE.search(body)
    return NormSource(
        id=f"rule:{path}",
        kind=NormKind.RULE,
        title=(heading.group(1) if heading else PurePosixPath(path).stem)[:MAX_TITLE_CHARS],
        path=path,
        status=NormStatus.IN_FORCE,
        content_hash=_hash(text),
        scope=tuple(PATH_ITEM_RE.findall(frontmatter.group(1))) if frontmatter else (),
    )
