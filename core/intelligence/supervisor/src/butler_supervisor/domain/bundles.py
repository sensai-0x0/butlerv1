"""BehaviourBundle (ADR-0009): the only thing the Supervisor can change in-app, after the person approves.

`bundle_version` is the sha256 of the bundle's canonical JSON bytes. Butler.app never re-serialises a bundle:
it hashes the exact bytes it stores, and the runtime refuses bytes that are not in canonical form.
"""

from __future__ import annotations

from typing import Annotated, Literal

from pydantic import Field, model_validator

from butler_supervisor.domain.primitives import (
    ModelId,
    ModelTier,
    ProfileName,
    PromptVersion,
    ProviderName,
    SearchableMemoryTier,
    Sha256,
    Slug,
    StrictModel,
    canonical_json,
    sha256_hex,
)

Family = Annotated[str, Field(pattern=r"^[a-z][a-z0-9_]{0,31}$")]


class ProfileSpec(StrictModel):
    max_output_tokens: Annotated[int, Field(ge=1, le=128_000)]
    tier: ModelTier | None = None


class ModelChoice(StrictModel):
    provider: ProviderName
    model: ModelId
    effort: Literal["low", "medium", "high"] | None = None


class TierTable(StrictModel):
    fast: tuple[ModelChoice, ...] = Field(min_length=1, max_length=4)
    standard: tuple[ModelChoice, ...] = Field(min_length=1, max_length=4)
    deep: tuple[ModelChoice, ...] = Field(min_length=1, max_length=4)


class RetrievalPlanSpec(StrictModel):
    family_tiers: dict[Family, tuple[SearchableMemoryTier, ...]] = Field(min_length=1, max_length=16)
    procedural_cues: bool = True
    episodic_cues: bool = True
    per_tier_quota: Annotated[int, Field(ge=1, le=6)] = 3

    @model_validator(mode="after")
    def _non_empty_unique(self) -> RetrievalPlanSpec:
        for family, tiers in self.family_tiers.items():
            if not tiers or len(set(tiers)) != len(tiers):
                raise ValueError(f"retrieval plan for {family} needs unique tiers")
        return self


class Guardrail(StrictModel):
    metric: Literal["error_rate", "card_invalid_rate", "low_confidence_rate", "p95_first_event_ms", "retry_rate",
                    "cost_micros_per_turn"]
    comparator: Literal["max_increase_abs", "max_increase_ratio", "max_value"]
    threshold: Annotated[float, Field(ge=0)]
    window_turns: Annotated[int, Field(ge=5, le=1000)]


SupervisionLevel = Literal["none", "reflect", "card"]


class BehaviourBundle(StrictModel):
    bundle_schema_version: Literal[1] = 1
    parent_version: Sha256 | None = None
    profiles: dict[ProfileName, ProfileSpec] = Field(min_length=1, max_length=64)
    tiers: TierTable
    retrieval_plan: RetrievalPlanSpec
    prompt_versions: dict[Family, PromptVersion] = Field(max_length=32)
    supervision_defaults: dict[Slug, SupervisionLevel] = Field(max_length=32)
    guardrails: tuple[Guardrail, ...] = Field(max_length=16)

    @model_validator(mode="after")
    def _prompt_versions_match_family(self) -> BehaviourBundle:
        for family, version in self.prompt_versions.items():
            if not version.startswith(f"{family}-v"):
                raise ValueError(f"prompt version {version} does not belong to family {family}")
        return self

    def canonical_bytes(self) -> bytes:
        return canonical_json(self.model_dump(mode="json", exclude_none=True)).encode("utf-8")

    def version(self) -> str:
        return sha256_hex(self.model_dump(mode="json", exclude_none=True))


def load_canonical(raw: bytes, expected_version: str | None = None) -> BehaviourBundle:
    """Parse bundle bytes, refusing anything that is not already canonical or does not match its version."""
    bundle = BehaviourBundle.model_validate_json(raw)
    if bundle.canonical_bytes() != raw:
        raise ValueError("bundle bytes are not canonical")
    if expected_version is not None and bundle.version() != expected_version:
        raise ValueError("bundle bytes do not match the expected version")
    return bundle
