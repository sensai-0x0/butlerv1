"""Named model profiles resolved to provider + model from config, never at call sites."""

from __future__ import annotations

import json
from collections.abc import Mapping
from dataclasses import dataclass, replace
from pathlib import Path
from typing import Any, get_args

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.providers.base import CallContext, CapabilityRegistry, CredentialSupplier, Effort, ModelProvider

_EFFORTS = frozenset(get_args(Effort))


@dataclass(frozen=True)
class Profile:
    provider: str
    model: str
    max_output_tokens: int
    effort: Effort | None = None

    @classmethod
    def from_dict(cls, raw: Mapping[str, Any]) -> Profile:
        provider, model, max_out = raw.get("provider"), raw.get("model"), raw.get("maxOutputTokens")
        effort = raw.get("effort")
        if not isinstance(provider, str) or not isinstance(model, str) or not provider or not model:
            raise ValueError("profile needs provider and model strings")
        if not isinstance(max_out, int) or isinstance(max_out, bool) or not 1 <= max_out <= 128_000:
            raise ValueError("profile maxOutputTokens must be 1..128000")
        if effort is not None and effort not in _EFFORTS:
            raise ValueError(f"profile effort must be one of {sorted(_EFFORTS)}")
        return cls(provider=provider, model=model, max_output_tokens=max_out, effort=effort)


# Anthropic is the first activated adapter (D1). The model is Claude Opus 5.5; effort is set
# explicitly because its default ("medium") differs from other models.
ANTHROPIC_PROFILES: dict[str, Profile] = {
    "chat.default": Profile("anthropic", "claude-opus-5-5", 16_000, "medium"),
    "extract.structured": Profile("anthropic", "claude-opus-5-5", 16_000, "medium"),
}
FAKE_PROFILES: dict[str, Profile] = {
    name: replace(p, provider="fake", model="fake-1", effort=None) for name, p in ANTHROPIC_PROFILES.items()
}


def load_profiles(path: Path) -> dict[str, Profile]:
    raw = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw, dict) or not raw:
        raise ValueError("profiles file must be a non-empty JSON object")
    return {name: Profile.from_dict(body) for name, body in raw.items()}


@dataclass(frozen=True)
class Route:
    provider: ModelProvider
    context: CallContext


class ModelRouter:
    def __init__(self, profiles: Mapping[str, Profile], registry: CapabilityRegistry) -> None:
        for name, profile in profiles.items():
            registry.provider(profile.provider)  # fail fast on a profile pointing at a missing adapter
            if "." not in name:
                raise ValueError(f"profile name '{name}' must be dotted, e.g. chat.default")
        self._profiles = dict(profiles)
        self._registry = registry

    def resolve(self, profile_name: str, credentials: CredentialSupplier, max_output_tokens: int | None) -> Route:
        profile = self._profiles.get(profile_name)
        if profile is None:
            raise RuntimeFault(ErrorCode.INVALID_REQUEST, "Unknown model profile.")
        limit = min(max_output_tokens or profile.max_output_tokens, profile.max_output_tokens)
        return Route(
            provider=self._registry.provider(profile.provider),
            context=CallContext(
                model=profile.model, max_output_tokens=limit, effort=profile.effort, credentials=credentials
            ),
        )

    def capabilities(self) -> tuple[Any, ...]:
        seen: dict[tuple[str, str], Any] = {}
        for profile in self._profiles.values():
            key = (profile.provider, profile.model)
            if key not in seen:
                seen[key] = self._registry.capabilities(profile.provider, profile.model)
        return tuple(seen.values())
