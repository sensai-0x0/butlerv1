"""Playbooks: multi-step workflows as data. Each stage names a skill and how many steps it may take; the engine
pivots within that skill, so every stage starts from everything the earlier stages found.
"""

from __future__ import annotations

import tomllib
from importlib import resources

from pydantic import Field

from sensai_osint.models import Strict, SubjectKind
from sensai_osint.skills import SKILLS


class Stage(Strict):
    skill: str
    max_steps: int = Field(default=20, ge=1, le=200)


class Playbook(Strict):
    name: str
    summary: str
    subjects: tuple[SubjectKind, ...]
    stages: tuple[Stage, ...] = Field(min_length=1)


def load_all() -> dict[str, Playbook]:
    books = {}
    for entry in resources.files("sensai_osint").joinpath("playbooks").iterdir():
        if entry.name.endswith(".toml"):
            book = Playbook.model_validate(tomllib.loads(entry.read_text(encoding="utf-8")))
            for stage in book.stages:
                if stage.skill not in SKILLS and stage.skill != "osint-pivot":
                    raise ValueError(f"playbook {book.name} names unknown skill {stage.skill}")
            books[book.name] = book
    return books
