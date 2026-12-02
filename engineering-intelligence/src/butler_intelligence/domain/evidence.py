"""Pointers that justify a knowledge candidate. Evidence references, never copies, raw content."""

from __future__ import annotations

from dataclasses import dataclass
from enum import StrEnum

MAX_NOTE_CHARS = 200


class EvidenceKind(StrEnum):
    EXPERIENCE = "experience"
    TEST = "test"
    COMMIT = "commit"
    FILE = "file"
    DOC = "doc"
    HUMAN = "human"


@dataclass(frozen=True, slots=True)
class Evidence:
    kind: EvidenceKind
    ref: str
    note: str = ""

    def __post_init__(self) -> None:
        if not self.ref.strip():
            raise ValueError("Evidence.ref is required")
        if len(self.note) > MAX_NOTE_CHARS:
            raise ValueError(f"Evidence.note exceeds {MAX_NOTE_CHARS} chars")

    def to_token(self) -> str:
        return f"{self.kind.value}:{self.ref}"

    @classmethod
    def from_token(cls, token: str, note: str = "") -> Evidence:
        kind_raw, sep, ref = token.partition(":")
        if not sep:
            raise ValueError(f"Evidence token must look like 'kind:ref', got {token!r}")
        return cls(kind=EvidenceKind(kind_raw), ref=ref, note=note)
