"""Versioned system prompts (P4.2). One file per task family and version: `prompts/<family>-v<n>.md`.

The runtime fills `instructions` from the registry when the caller sends none, and stamps the
prompt version on the call so traces and the M5 learning loop can attribute outcomes to it.
Callers may send their own instructions; those are tagged `caller`.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from functools import cache
from importlib import resources

_NAME = re.compile(r"^(?P<family>[a-z]+)-v(?P<version>[0-9]+)\.md$")
FALLBACK_FAMILY = "chat"


@dataclass(frozen=True)
class Prompt:
    family: str
    version: int
    text: str

    @property
    def version_id(self) -> str:
        return f"{self.family}-v{self.version}"


@cache
def registry() -> dict[str, Prompt]:
    """Latest version per family, loaded once from package data."""
    latest: dict[str, Prompt] = {}
    for entry in resources.files("butler_runtime.prompts").iterdir():
        match = _NAME.match(entry.name)
        if not match:
            continue
        prompt = Prompt(match["family"], int(match["version"]), entry.read_text(encoding="utf-8").strip())
        current = latest.get(prompt.family)
        if current is None or prompt.version > current.version:
            latest[prompt.family] = prompt
    if FALLBACK_FAMILY not in latest:
        raise RuntimeError("the chat prompt is missing from butler_runtime/prompts")
    return latest


def prompt_for_profile(profile_name: str) -> Prompt:
    family = profile_name.split(".", 1)[0]
    prompts = registry()
    return prompts.get(family, prompts[FALLBACK_FAMILY])
