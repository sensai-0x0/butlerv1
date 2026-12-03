"""Named profiles resolved to a provider + model, with complexity-based tier selection.

A profile is either *fixed* (one provider/model) or *tiered*: the tier comes from the profile
(e.g. summarize.fast) or, for auto profiles (chat.default), from `complexity.classify`. Each tier
has an ordered list of model choices; the first whose provider is enabled (has a key and was
started by the host) wins. Call sites only ever name profiles, never model ids.
"""

from __future__ import annotations

import json
from collections.abc import Iterable, Mapping
from dataclasses import dataclass, field, replace
from pathlib import Path
from typing import TYPE_CHECKING, Any, get_args

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.messages import ModelCapabilities, ModelRequest
from butler_runtime.providers.base import CallContext, CapabilityRegistry, CredentialSupplier, Effort, ModelProvider
from butler_runtime.runtime.complexity import Decision, Tier, classify

if TYPE_CHECKING:
    from butler_runtime.runtime.behaviour import Behaviour

_EFFORTS = frozenset(get_args(Effort))


@dataclass(frozen=True)
class ModelChoice:
    provider: str
    model: str
    effort: Effort | None = None

    @classmethod
    def from_dict(cls, raw: Mapping[str, Any]) -> ModelChoice:
        provider, model, effort = raw.get("provider"), raw.get("model"), raw.get("effort")
        if not isinstance(provider, str) or not isinstance(model, str) or not provider or not model:
            raise ValueError("a model choice needs provider and model strings")
        if effort is not None and effort not in _EFFORTS:
            raise ValueError(f"effort must be one of {sorted(_EFFORTS)}")
        return cls(provider, model, effort)


@dataclass(frozen=True)
class Profile:
    """Fixed profile: always this provider and model."""

    provider: str
    model: str
    max_output_tokens: int
    effort: Effort | None = None

    @classmethod
    def from_dict(cls, raw: Mapping[str, Any]) -> Profile:
        choice = ModelChoice.from_dict(raw)
        return cls(choice.provider, choice.model, _max_out(raw), choice.effort)


@dataclass(frozen=True)
class TieredProfile:
    """Tiered profile: `tier=None` means classify each request (auto)."""

    max_output_tokens: int
    tier: Tier | None = None
    # Models this profile prefers when their provider is enabled; otherwise the tier decides. Keeps a
    # pinned choice (e.g. Sonnet for edits) from breaking runtimes that do not have that provider.
    prefer: tuple[ModelChoice, ...] = ()

    @classmethod
    def from_dict(cls, raw: Mapping[str, Any]) -> TieredProfile:
        tier = raw.get("tier")
        if tier not in (*[t.value for t in Tier], "auto"):
            raise ValueError("tier must be fast, standard, deep or auto")
        return cls(_max_out(raw), None if tier == "auto" else Tier(tier))


AnyProfile = Profile | TieredProfile
Tiers = Mapping[Tier, tuple[ModelChoice, ...]]


def _max_out(raw: Mapping[str, Any]) -> int:
    value = raw.get("maxOutputTokens")
    if not isinstance(value, int) or isinstance(value, bool) or not 1 <= value <= 128_000:
        raise ValueError("maxOutputTokens must be 1..128000")
    return value


# Fast: Haiku (or Gemini Flash). Standard/deep: Opus 5.5 at medium/high effort; Gemini Pro is the
# fallback when only a Gemini key is configured. Reordered by --fast-provider or a profiles file.
DEFAULT_TIERS: dict[Tier, tuple[ModelChoice, ...]] = {
    Tier.FAST: (ModelChoice("anthropic", "claude-haiku-5-5", "low"), ModelChoice("gemini", "gemini-2.5-flash")),
    Tier.STANDARD: (ModelChoice("anthropic", "claude-opus-5-5", "medium"), ModelChoice("gemini", "gemini-2.5-pro")),
    Tier.DEEP: (ModelChoice("anthropic", "claude-opus-5-5", "high"), ModelChoice("gemini", "gemini-2.5-pro")),
}
FAKE_TIERS: dict[Tier, tuple[ModelChoice, ...]] = {t: (ModelChoice("fake", f"fake-{t.value}"),) for t in Tier}

DEFAULT_PROFILES: dict[str, AnyProfile] = {
    "chat.default": TieredProfile(16_000),
    "reflect.card": TieredProfile(800, Tier.FAST),  # per-turn reasoning card (ADR-0021)
    "supervise.reflect": TieredProfile(4_000, Tier.STANDARD),  # Supervisor session reflection (S5, ADR-0020)
    # The Supervisor's memory agent (ADR-0027): Opus judges each record's value, Sonnet writes amendments.
    "supervise.memory_judge": TieredProfile(2_000, Tier.DEEP),
    "supervise.memory_edit": TieredProfile(1_500, Tier.STANDARD,
                                           prefer=(ModelChoice("anthropic", "claude-sonnet-5-5"),)),
    "chat.auto": TieredProfile(16_000),
    "summarize.fast": TieredProfile(2_000, Tier.FAST),
    "classify.fast": TieredProfile(1_000, Tier.FAST),
    "classify.intent": TieredProfile(300, Tier.FAST),
    "plan.goal": TieredProfile(8_000, Tier.DEEP),
    "extract.structured": TieredProfile(8_000, Tier.STANDARD),
    "draft.standard": TieredProfile(4_000, Tier.STANDARD),
    "critique.standard": TieredProfile(2_000, Tier.STANDARD),
    "reason.deep": TieredProfile(32_000, Tier.DEEP),
}
# Kept for callers that pin profiles to one provider (tests, the dev CLI).
ANTHROPIC_PROFILES: dict[str, AnyProfile] = DEFAULT_PROFILES
FAKE_PROFILES: dict[str, AnyProfile] = DEFAULT_PROFILES


def prefer_fast_provider(tiers: Tiers, provider: str) -> dict[Tier, tuple[ModelChoice, ...]]:
    """Move `provider` to the front of the fast tier (e.g. Gemini Flash before Haiku)."""
    fast = tiers[Tier.FAST]
    ordered = tuple(c for c in fast if c.provider == provider) + tuple(c for c in fast if c.provider != provider)
    return {**tiers, Tier.FAST: ordered}


def load_profiles(path: Path) -> tuple[dict[str, AnyProfile], dict[Tier, tuple[ModelChoice, ...]] | None]:
    """`{"profiles": {...}, "tiers": {...}}`, or a flat profiles object (legacy)."""
    raw = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(raw, dict) or not raw:
        raise ValueError("profiles file must be a non-empty JSON object")
    profiles_raw = raw.get("profiles", raw) if "profiles" in raw or "tiers" in raw else raw
    profiles: dict[str, AnyProfile] = {}
    for name, body in profiles_raw.items():
        if not isinstance(body, dict):
            raise ValueError(f"profile {name} must be an object")
        profiles[name] = TieredProfile.from_dict(body) if "tier" in body else Profile.from_dict(body)
    tiers = None
    if "tiers" in raw:
        tiers = {Tier(name): tuple(ModelChoice.from_dict(c) for c in choices) for name, choices in raw["tiers"].items()}
        if set(tiers) != set(Tier):
            raise ValueError("tiers must define fast, standard and deep")
    return profiles, tiers


@dataclass(frozen=True)
class Route:
    provider: ModelProvider
    context: CallContext
    decision: Decision | None = None


@dataclass
class ModelRouter:
    profiles: Mapping[str, AnyProfile]
    registry: CapabilityRegistry
    tiers: Tiers = field(default_factory=lambda: DEFAULT_TIERS)
    enabled: frozenset[str] | None = None  # None: every registered provider
    behaviour: Behaviour | None = None  # the behaviour bundle in force; None: the built-in defaults

    def active_behaviour(self) -> Behaviour:
        from butler_runtime.runtime.behaviour import default_behaviour

        return self.behaviour or default_behaviour()

    def __post_init__(self) -> None:
        self.profiles = dict(self.profiles)
        for name, profile in self.profiles.items():
            if "." not in name:
                raise ValueError(f"profile name '{name}' must be dotted, e.g. chat.default")
            if isinstance(profile, Profile):
                self.registry.provider(profile.provider)  # fail fast on a missing adapter
        if not any(self._available(t) for t in Tier):
            raise ValueError("no tier has a registered, enabled provider")

    def _usable(self, provider: str) -> bool:
        return provider in self.registry.names and (self.enabled is None or provider in self.enabled)

    def _available(self, tier: Tier) -> tuple[ModelChoice, ...]:
        return tuple(c for c in self.tiers.get(tier, ()) if self._usable(c.provider))

    def resolve(self, profile_name: str, credentials: CredentialSupplier, max_output_tokens: int | None,
                request: ModelRequest | None = None) -> Route:
        profile = self.profiles.get(profile_name)
        if profile is None:
            raise RuntimeFault(ErrorCode.INVALID_REQUEST, "Unknown model profile.")
        if isinstance(profile, Profile):
            choice, decision = ModelChoice(profile.provider, profile.model, profile.effort), None
        else:
            decision = classify(request, fixed=profile.tier) if request is not None else Decision(
                profile.tier or Tier.STANDARD, ("no_request",))
            preferred = [c for c in profile.prefer if self._usable(c.provider)]
            choice = preferred[0] if preferred else self._choose(decision.tier)
        provider = self.registry.provider(choice.provider)
        caps = provider.capabilities(choice.model)
        limit = min(max_output_tokens or profile.max_output_tokens, profile.max_output_tokens,
                    caps.max_output_tokens or profile.max_output_tokens)
        context = CallContext(model=choice.model, max_output_tokens=limit, effort=choice.effort,
                              credentials=credentials, tier=decision.tier.value if decision else None,
                              route_reasons=decision.reasons if decision else ())
        return Route(provider=provider, context=context, decision=decision)

    def _choose(self, tier: Tier) -> ModelChoice:
        # Prefer the requested tier; if no provider serves it, step to the nearest tier that has one.
        order = {Tier.FAST: (Tier.FAST, Tier.STANDARD, Tier.DEEP),
                 Tier.STANDARD: (Tier.STANDARD, Tier.DEEP, Tier.FAST),
                 Tier.DEEP: (Tier.DEEP, Tier.STANDARD, Tier.FAST)}[tier]
        for candidate_tier in order:
            available = self._available(candidate_tier)
            if available:
                return available[0]
        raise RuntimeFault(ErrorCode.POLICY_DENIED, "No cloud model is configured.")  # pragma: no cover

    def capabilities(self) -> tuple[ModelCapabilities, ...]:
        seen: dict[tuple[str, str], ModelCapabilities] = {}
        choices: Iterable[ModelChoice] = [
            *(c for t in Tier for c in self._available(t)),
            *(ModelChoice(p.provider, p.model) for p in self.profiles.values() if isinstance(p, Profile)),
        ]
        for choice in choices:
            key = (choice.provider, choice.model)
            if key not in seen:
                seen[key] = self.registry.capabilities(choice.provider, choice.model)
        return tuple(seen.values())


def with_tiers(router: ModelRouter, tiers: Tiers) -> ModelRouter:
    return replace(router, tiers=tiers)
