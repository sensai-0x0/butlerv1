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
# Profiles whose task differs from their family's default prompt. The family stays the profile prefix for
# routing and policy (e.g. `supervise.*` never gets product memory); only the prompt comes from here.
PROFILE_PROMPT_FAMILY: dict[str, str] = {
    "supervise.memory_judge": "memoryjudge",
    "supervise.memory_edit": "memoryedit",
}


@dataclass(frozen=True)
class Prompt:
    family: str
    version: int
    text: str

    @property
    def version_id(self) -> str:
        return f"{self.family}-v{self.version}"


@cache
def all_prompts() -> dict[str, Prompt]:
    """Every shipped prompt by version id (`chat-v1`), loaded once from package data."""
    found: dict[str, Prompt] = {}
    for entry in resources.files("butler_runtime.prompts").iterdir():
        match = _NAME.match(entry.name)
        if match:
            prompt = Prompt(match["family"], int(match["version"]), entry.read_text(encoding="utf-8").strip())
            found[prompt.version_id] = prompt
    return found


def shipped_versions() -> dict[str, tuple[str, ...]]:
    """Family → the version ids shipped for it; a behaviour bundle may pin only these."""
    out: dict[str, list[str]] = {}
    for prompt in sorted(all_prompts().values(), key=lambda p: (p.family, p.version)):
        out.setdefault(prompt.family, []).append(prompt.version_id)
    return {f: tuple(v) for f, v in out.items()}


@cache
def registry() -> dict[str, Prompt]:
    """Latest version per family."""
    latest: dict[str, Prompt] = {}
    for prompt in all_prompts().values():
        current = latest.get(prompt.family)
        if current is None or prompt.version > current.version:
            latest[prompt.family] = prompt
    if FALLBACK_FAMILY not in latest:
        raise RuntimeError("the chat prompt is missing from butler_runtime/prompts")
    return latest


def prompt_for_profile(profile_name: str, pinned: dict[str, str] | None = None) -> Prompt:
    """The family's pinned version (from the behaviour bundle) if shipped, else its latest."""
    family = PROFILE_PROMPT_FAMILY.get(profile_name, profile_name.split(".", 1)[0])
    version = (pinned or {}).get(family)
    if version is not None and version in all_prompts():
        return all_prompts()[version]
    prompts = registry()
    return prompts.get(family, prompts[FALLBACK_FAMILY])
