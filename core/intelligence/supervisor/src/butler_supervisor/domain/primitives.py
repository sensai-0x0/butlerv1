"""Shared primitives: strict immutable models, bounded identifiers, epistemic labels, evidence references."""

from __future__ import annotations

import hashlib
import json
from enum import StrEnum
from typing import Annotated, Any, Literal

from pydantic import AwareDatetime, BaseModel, ConfigDict, Field

# Identifiers and version strings are pattern-bound so they can never carry free text.
ID_PATTERN = r"^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$"
VERSION_PATTERN = r"^[A-Za-z0-9][A-Za-z0-9_.:+-]{0,127}$"
SHA256_PATTERN = r"^[0-9a-f]{64}$"
SLUG_PATTERN = r"^[a-z][a-z0-9_]{0,47}$"
DOTTED_PATTERN = r"^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)*$"
PROFILE_PATTERN = r"^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$"
PROMPT_VERSION_PATTERN = r"^[a-z]+-v[0-9]{1,4}$"
MODEL_ID_PATTERN = r"^[a-z0-9][a-z0-9._-]{0,63}$"
PROVIDER_PATTERN = r"^[a-z][a-z0-9_-]{0,31}$"

Id = Annotated[str, Field(pattern=ID_PATTERN)]
VersionId = Annotated[str, Field(pattern=VERSION_PATTERN)]
Sha256 = Annotated[str, Field(pattern=SHA256_PATTERN)]
Slug = Annotated[str, Field(pattern=SLUG_PATTERN)]
DottedName = Annotated[str, Field(pattern=DOTTED_PATTERN, max_length=64)]
ProfileName = Annotated[str, Field(pattern=PROFILE_PATTERN, max_length=64)]
PromptVersion = Annotated[str, Field(pattern=PROMPT_VERSION_PATTERN)]
ModelId = Annotated[str, Field(pattern=MODEL_ID_PATTERN)]
ProviderName = Annotated[str, Field(pattern=PROVIDER_PATTERN)]
Unit = Annotated[float, Field(ge=0.0, le=1.0)]
Timestamp = AwareDatetime

ModelTier = Literal["fast", "standard", "deep"]
MemoryTier = Literal["working", "episodic", "semantic", "procedural"]
SearchableMemoryTier = Literal["episodic", "semantic", "procedural"]
Workspace = Annotated[str, Field(pattern=ID_PATTERN)]


class StrictModel(BaseModel):
    """Immutable, unknown fields rejected (additionalProperties: false), whitespace stripped."""

    model_config = ConfigDict(frozen=True, extra="forbid", str_strip_whitespace=True)


class EpistemicStatus(StrEnum):
    OBSERVED = "observed"
    INFERRED = "inferred"
    HYPOTHESIS = "hypothesis"
    VERIFIED = "verified"
    DECISION = "decision"


class Sensitivity(StrEnum):
    PUBLIC = "public"
    INTERNAL = "internal"
    CONFIDENTIAL = "confidential"
    RESTRICTED = "restricted"


class Domain(StrEnum):
    PRODUCT_RUNTIME = "product_runtime"
    GOVERNANCE = "governance"
    EVALUATION = "evaluation"
    SUPERVISOR = "supervisor"


class ActorType(StrEnum):
    PERSON = "person"
    BUTLER_APP = "butler_app"
    RUNTIME = "runtime"
    SUPERVISOR = "supervisor"


EvidenceSourceType = Literal[
    "event", "eval_run", "deterministic_check", "experiment", "reflection", "finding", "repo_artifact", "bundle"
]
# Only these evidence sources can make something "verified" (never model output).
INDEPENDENT_EVIDENCE: frozenset[str] = frozenset({"eval_run", "deterministic_check", "experiment"})


class EvidenceRef(StrictModel):
    evidence_id: Id
    source_type: EvidenceSourceType
    source_id: Id
    source_version: VersionId | None = None
    content_hash: Sha256 | None = None
    locator: Annotated[str, Field(pattern=r"^[A-Za-z0-9_./:#-]{1,256}$")] | None = None
    observed_at: Timestamp
    sensitivity: Sensitivity = Sensitivity.INTERNAL


class Claim(StrictModel):
    """One statement in a reflection. Factual claims must cite evidence (dossier §5)."""

    text: str = Field(min_length=1, max_length=500)
    epistemic_status: EpistemicStatus
    evidence_ids: tuple[Id, ...] = Field(default=(), max_length=10)


def canonical_json(value: Any) -> str:
    """Canonical form for hashing: sorted keys, no whitespace, UTF-8. Producers hash exactly these bytes."""
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False, allow_nan=False)


def sha256_hex(value: Any) -> str:
    return hashlib.sha256(canonical_json(value).encode("utf-8")).hexdigest()


VersionMap = Annotated[dict[Annotated[str, Field(pattern=SLUG_PATTERN)], VersionId], Field(max_length=16)]
