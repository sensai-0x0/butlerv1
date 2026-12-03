"""Model request/response/capability mirrors of shared/schemas/runtime/*.schema.json."""

from __future__ import annotations

from typing import Annotated, Any, Literal
from uuid import UUID

from pydantic import Field

from butler_runtime.api.base import WireModel
from butler_runtime.api.supervision import (
    BundleVersion,
    ReasoningCard,
    SearchableMemoryTier,
    SupervisionLevel,
    TurnReflection,
)

TOOL_NAME_PATTERN = r"^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)*$"
PROVIDER_PATTERN = r"^[a-z][a-z0-9_-]{0,31}$"
PROFILE_PATTERN = r"^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$"

Id = Annotated[str, Field(min_length=1, max_length=128)]
ToolName = Annotated[str, Field(pattern=TOOL_NAME_PATTERN, max_length=64)]


class TextPart(WireModel):
    type: Literal["text"] = "text"
    text: str = Field(max_length=200_000)


class ToolCallPart(WireModel):
    type: Literal["tool_call"] = "tool_call"
    id: Id
    name: ToolName
    arguments: dict[str, Any]


class ToolResultPart(WireModel):
    type: Literal["tool_result"] = "tool_result"
    tool_call_id: Id
    content: str = Field(max_length=200_000)
    is_error: bool


ContentPart = Annotated[TextPart | ToolCallPart | ToolResultPart, Field(discriminator="type")]


class Message(WireModel):
    role: Literal["user", "assistant"]
    content: tuple[ContentPart, ...] = Field(min_length=1, max_length=64)


class ToolDefinition(WireModel):
    name: ToolName
    description: str = Field(min_length=1, max_length=2000)
    input_schema: dict[str, Any]


class RequestMetadata(WireModel):
    prompt_version: str | None = Field(default=None, max_length=64)
    session_id: str | None = Field(default=None, max_length=128)
    transaction_id: UUID | None = None
    context_ref_ids: tuple[Annotated[str, Field(max_length=128)], ...] | None = Field(default=None, max_length=64)
    complexity_hint: Literal["fast", "standard", "deep"] | None = None
    use_context: bool | None = None
    include_sensitive: bool | None = None
    supervision: SupervisionLevel | None = None


class ModelRequest(WireModel):
    request_id: Id
    model_profile: str = Field(pattern=PROFILE_PATTERN, max_length=64)
    instructions: str | None = Field(default=None, max_length=32_000)
    messages: tuple[Message, ...] = Field(min_length=1, max_length=500)
    response_schema: dict[str, Any] | None = None
    tools: tuple[ToolDefinition, ...] | None = Field(default=None, max_length=64)
    max_output_tokens: int | None = Field(default=None, ge=1, le=128_000)
    metadata: RequestMetadata | None = None


class ToolCallProposal(WireModel):
    id: Id
    name: ToolName
    arguments: dict[str, Any]


class Usage(WireModel):
    input_tokens: int = Field(ge=0)
    output_tokens: int = Field(ge=0)
    cache_read_tokens: int | None = Field(default=None, ge=0)
    cache_write_tokens: int | None = Field(default=None, ge=0)


FinishReason = Literal["stop", "length", "tool_use", "refusal", "cancelled"]
TierName = Literal["fast", "standard", "deep"]


class SourceRef(WireModel):
    id: Id
    source_ref: str = Field(min_length=1, max_length=256)
    title: str | None = Field(default=None, max_length=200)
    memory_tier: SearchableMemoryTier | None = None


class ModelResponse(WireModel):
    request_id: Id
    content: str | None
    structured_output: dict[str, Any] | None
    tool_calls: tuple[ToolCallProposal, ...] = Field(max_length=32)
    finish_reason: FinishReason
    usage: Usage
    provider: str = Field(pattern=PROVIDER_PATTERN)
    model: str = Field(min_length=1, max_length=128)
    sources: tuple[SourceRef, ...] | None = Field(default=None, max_length=20)
    tier: TierName | None = None
    prompt_version: str | None = Field(default=None, max_length=64)
    tool_rounds: int | None = Field(default=None, ge=0, le=8)
    card: ReasoningCard | None = None
    reflection: TurnReflection | None = None
    bundle_version: BundleVersion | None = None

    _OPTIONAL = ("sources", "tier", "prompt_version", "tool_rounds", "card", "reflection", "bundle_version")

    def to_wire(self) -> dict[str, Any]:
        # content and structuredOutput are required-but-nullable on the wire; the rest are omitted when unset.
        wire = self.model_dump(by_alias=True, mode="json", exclude={"usage", *self._OPTIONAL})
        wire["usage"] = self.usage.to_wire()
        for name in self._OPTIONAL:
            value = getattr(self, name)
            if value is None:
                continue
            key = self.__class__.model_fields[name].alias or name
            if isinstance(value, tuple):
                wire[key] = [item.to_wire() for item in value]
            elif hasattr(value, "to_wire"):
                wire[key] = value.to_wire()
            else:
                wire[key] = value
        return wire


class ModelCapabilities(WireModel):
    provider: str = Field(pattern=PROVIDER_PATTERN)
    model: str = Field(min_length=1, max_length=128)
    streaming: bool
    structured_output: bool
    tool_calling: bool
    vision: bool
    reasoning: bool
    context_window: int | None = Field(ge=1)
    max_output_tokens: int | None = Field(ge=1)

    def to_wire(self) -> dict[str, Any]:
        return self.model_dump(by_alias=True, mode="json")
