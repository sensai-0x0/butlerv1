"""Behaviour bundles (ADR-0022, Supervisor S6): the operational layer as one versioned, canonical document.

A bundle fixes profiles, the cloud tier table, the retrieval plan, which shipped prompt version each family uses,
and default supervision levels. Its version is the SHA-256 of its canonical JSON bytes (sorted keys, no spaces,
UTF-8), the same bytes `butler_supervisor.domain.bundles.BehaviourBundle` produces; the runtime refuses bytes that
are not canonical. Without `--bundle` the runtime runs `default_bundle()`, and every response is stamped with the
version it ran under, so every observation the Supervisor sees is version-scoped.

The runtime only reads a bundle. Choosing, approving and promoting one is Butler.app's (Swift) job.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from functools import cache
from pathlib import Path
from typing import Any, get_args

from butler_runtime.api.supervision import SearchableMemoryTier
from butler_runtime.orchestration.retrieval_plan import DEFAULT_FAMILY_TIERS, DEFAULT_PER_TIER
from butler_runtime.providers.base import Effort
from butler_runtime.runtime.complexity import Tier
from butler_runtime.runtime.model_router import DEFAULT_PROFILES, DEFAULT_TIERS, ModelChoice, TieredProfile
from butler_runtime.runtime.prompts import registry, shipped_versions

LEVELS = frozenset({"none", "reflect", "card"})
SEARCHABLE = frozenset(get_args(SearchableMemoryTier))
EFFORTS = frozenset(get_args(Effort))
TOP_KEYS = {"bundle_schema_version", "parent_version", "profiles", "tiers", "retrieval_plan", "prompt_versions",
            "supervision_defaults", "guardrails"}


SUPERVISOR_PROFILE_PREFIX = "supervise."


def shipped_models() -> frozenset[tuple[str, str]]:
    """(provider, model) pairs this runtime ships with: the default tier table and the profiles' preferred models.
    A bundle may reorder or regroup these, never name another (AUTHORITY.md, `bundle.routing`)."""
    pairs = {(c.provider, c.model) for choices in DEFAULT_TIERS.values() for c in choices}
    pairs |= {(c.provider, c.model) for p in DEFAULT_PROFILES.values() if isinstance(p, TieredProfile)
              for c in p.prefer}
    return frozenset(pairs)


class BundleError(ValueError):
    """The bundle is not one the runtime can run (not canonical, unknown field, unshipped prompt, ...)."""


def canonical_bytes(document: dict[str, Any]) -> bytes:
    return json.dumps(document, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
                      allow_nan=False).encode("utf-8")


def bundle_version(document: dict[str, Any]) -> str:
    return hashlib.sha256(canonical_bytes(document)).hexdigest()


@dataclass(frozen=True)
class Behaviour:
    version: str
    profiles: dict[str, TieredProfile]
    tiers: dict[Tier, tuple[ModelChoice, ...]]
    family_tiers: dict[str, tuple[SearchableMemoryTier, ...]]
    per_tier: int
    procedural_cues: bool
    episodic_cues: bool
    prompt_versions: dict[str, str]
    supervision_defaults: dict[str, str]


def _choice(choice: ModelChoice) -> dict[str, Any]:
    out: dict[str, Any] = {"provider": choice.provider, "model": choice.model}
    if choice.effort is not None:
        out["effort"] = choice.effort
    return out


def default_bundle() -> dict[str, Any]:
    """The runtime's built-in behaviour as a bundle document: the Supervisor's baseline."""
    profiles: dict[str, Any] = {}
    for name, profile in DEFAULT_PROFILES.items():
        if isinstance(profile, TieredProfile):
            spec: dict[str, Any] = {"max_output_tokens": profile.max_output_tokens}
            if profile.tier is not None:
                spec["tier"] = profile.tier.value
            profiles[name] = spec
    return {
        "bundle_schema_version": 1,
        "profiles": profiles,
        "tiers": {tier.value: [_choice(c) for c in DEFAULT_TIERS[tier]] for tier in Tier},
        "retrieval_plan": {"family_tiers": {f: list(t) for f, t in DEFAULT_FAMILY_TIERS.items()},
                           "procedural_cues": True, "episodic_cues": True, "per_tier_quota": DEFAULT_PER_TIER},
        "prompt_versions": {family: prompt.version_id for family, prompt in sorted(registry().items())},
        "supervision_defaults": {},
        "guardrails": [],
    }


def _require(condition: bool, message: str) -> None:
    if not condition:
        raise BundleError(message)


def _profiles(raw: Any) -> dict[str, TieredProfile]:
    _require(isinstance(raw, dict) and 0 < len(raw) <= 64, "profiles must be a non-empty object")
    out = {}
    for name, spec in raw.items():
        _require(isinstance(spec, dict) and set(spec) <= {"max_output_tokens", "tier"} and "." in name,
                 f"profile {name} is not valid")
        tokens = spec.get("max_output_tokens")
        _require(isinstance(tokens, int) and 1 <= tokens <= 128_000, f"profile {name}: max_output_tokens")
        tier = spec.get("tier")
        _require(tier is None or tier in {t.value for t in Tier}, f"profile {name}: tier")
        out[name] = TieredProfile(tokens, Tier(tier) if tier else None)
    # The Supervisor's own profiles are not the Supervisor's to tune: a bundle carries them exactly as shipped.
    for name, default in DEFAULT_PROFILES.items():
        if name.startswith(SUPERVISOR_PROFILE_PREFIX) and isinstance(default, TieredProfile):
            bundled = out.get(name)
            _require(bundled is not None and (bundled.max_output_tokens, bundled.tier)
                     == (default.max_output_tokens, default.tier), f"profile {name} cannot be changed by a bundle")
    _require(all(n in DEFAULT_PROFILES or not n.startswith(SUPERVISOR_PROFILE_PREFIX) for n in out),
             "a bundle cannot add a supervise.* profile")
    return out


def _tiers(raw: Any) -> dict[Tier, tuple[ModelChoice, ...]]:
    _require(isinstance(raw, dict) and set(raw) == {t.value for t in Tier}, "tiers must be fast, standard, deep")
    out = {}
    for name, choices in raw.items():
        _require(isinstance(choices, list) and 1 <= len(choices) <= 4, f"tier {name} needs 1-4 choices")
        for c in choices:
            _require(isinstance(c, dict) and set(c) <= {"provider", "model", "effort"}
                     and isinstance(c.get("provider"), str) and isinstance(c.get("model"), str)
                     and c.get("effort", "low") in EFFORTS, f"tier {name}: model choice")
        _require(all((c["provider"], c["model"]) in shipped_models() for c in choices),
                 f"tier {name}: only models this runtime ships with")
        out[Tier(name)] = tuple(ModelChoice(c["provider"], c["model"], c.get("effort")) for c in choices)
    return out


def _retrieval(raw: Any) -> tuple[dict[str, tuple[SearchableMemoryTier, ...]], int, bool, bool]:
    _require(isinstance(raw, dict) and set(raw) <= {"family_tiers", "procedural_cues", "episodic_cues",
                                                    "per_tier_quota"}, "retrieval_plan is not valid")
    families = raw.get("family_tiers")
    _require(isinstance(families, dict) and 0 < len(families) <= 16, "retrieval_plan.family_tiers")
    for family, tiers in families.items():
        _require(isinstance(tiers, list) and 0 < len(tiers) == len(set(tiers)) and set(tiers) <= SEARCHABLE,
                 f"retrieval_plan.family_tiers.{family}")
    quota = raw.get("per_tier_quota", DEFAULT_PER_TIER)
    _require(isinstance(quota, int) and 1 <= quota <= 6, "retrieval_plan.per_tier_quota")
    cues = (raw.get("procedural_cues", True), raw.get("episodic_cues", True))
    _require(all(isinstance(c, bool) for c in cues), "retrieval_plan cues must be booleans")
    return {f: tuple(t) for f, t in families.items()}, quota, cues[0], cues[1]


def from_document(document: dict[str, Any]) -> Behaviour:
    _require(isinstance(document, dict) and set(document) <= TOP_KEYS and document.get("bundle_schema_version") == 1,
             "not a version 1 behaviour bundle")
    prompts = document.get("prompt_versions", {})
    shipped = shipped_versions()
    _require(isinstance(prompts, dict) and all(v in shipped.get(f, ()) for f, v in prompts.items()),
             "a pinned prompt version is not shipped with this runtime")
    supervision = document.get("supervision_defaults", {})
    _require(isinstance(supervision, dict) and set(supervision.values()) <= LEVELS, "supervision_defaults")
    family_tiers, quota, procedural, episodic = _retrieval(document.get("retrieval_plan"))
    return Behaviour(version=bundle_version(document), profiles=_profiles(document.get("profiles")),
                     tiers=_tiers(document.get("tiers")), family_tiers=family_tiers, per_tier=quota,
                     procedural_cues=procedural, episodic_cues=episodic, prompt_versions=dict(prompts),
                     supervision_defaults=dict(supervision))


def merge_profiles(defaults: dict[str, Any], bundled: dict[str, TieredProfile]) -> dict[str, Any]:
    """A bundle sets tokens and tiers; a default's preferred models (not part of a bundle) are kept."""
    merged = dict(defaults)
    for name, profile in bundled.items():
        base = defaults.get(name)
        prefer = base.prefer if isinstance(base, TieredProfile) else ()
        merged[name] = TieredProfile(profile.max_output_tokens, profile.tier, prefer)
    return merged


def load(path: Path) -> Behaviour:
    raw = path.read_bytes()
    try:
        document = json.loads(raw)
    except json.JSONDecodeError as error:
        raise BundleError("bundle is not JSON") from error
    _require(canonical_bytes(document) == raw, "bundle bytes are not canonical")
    return from_document(document)


@cache
def default_behaviour() -> Behaviour:
    return from_document(default_bundle())
