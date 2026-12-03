"""Params/results per method (shared/schemas/runtime/RuntimeMethods.schema.json)."""

from __future__ import annotations

from enum import StrEnum
from typing import Annotated, Any, Literal

from pydantic import Field, field_validator

from butler_runtime.api.base import WireModel
from butler_runtime.api.messages import (
    PROVIDER_PATTERN,
    TOOL_NAME_PATTERN,
    Id,
    ModelCapabilities,
    ModelRequest,
    ModelResponse,
)
from butler_runtime.api.supervision import SearchableMemoryTier


class Method(StrEnum):
    HELLO = "runtime.hello"
    PING = "runtime.ping"
    GENERATE = "runtime.generate"
    STREAM = "runtime.stream"
    CANCEL = "runtime.cancel"
    SHUTDOWN = "runtime.shutdown"
    CREDENTIALS_GET = "host.credentials.get"
    MEMORY_SEARCH = "host.memory.search"
    TOOL_PROPOSE = "host.tool.propose"


class Empty(WireModel):
    pass


class Ok(WireModel):
    ok: Literal[True] = True


class HostInfo(WireModel):
    app: Literal["butler-macos"]
    version: str = Field(min_length=1, max_length=32)


HostFeature = Literal["memory.search", "tool.propose"]


class HelloParams(WireModel):
    supported_versions: tuple[Annotated[int, Field(ge=1)], ...] = Field(min_length=1, max_length=8)
    host: HostInfo
    host_features: tuple[HostFeature, ...] | None = Field(default=None, max_length=8)


class HelloResult(WireModel):
    protocol_version: int = Field(ge=1)
    runtime_version: str = Field(min_length=1, max_length=32)
    capabilities: tuple[ModelCapabilities, ...] = Field(max_length=16)
    bundle_version: str | None = Field(default=None, pattern=r"^[0-9a-f]{64}$")

    def to_wire(self) -> dict[str, Any]:
        wire: dict[str, Any] = {
            "protocolVersion": self.protocol_version,
            "runtimeVersion": self.runtime_version,
            "capabilities": [c.to_wire() for c in self.capabilities],
        }
        if self.bundle_version is not None:
            wire["bundleVersion"] = self.bundle_version
        return wire


class GenerateParams(WireModel):
    request: ModelRequest


class GenerateResult(WireModel):
    response: ModelResponse

    def to_wire(self) -> dict[str, Any]:
        return {"response": self.response.to_wire()}


class CancelParams(WireModel):
    target_id: Id


class CancelResult(WireModel):
    cancelled: bool


class CredentialsGetParams(WireModel):
    provider: str = Field(pattern=PROVIDER_PATTERN)


class CredentialsGetResult(WireModel):
    provider: str = Field(pattern=PROVIDER_PATTERN)
    secret: str = Field(min_length=1, max_length=4096, repr=False)


class MemorySearchParams(WireModel):
    query: str = Field(min_length=1, max_length=2000)
    limit: int = Field(ge=1, le=20)
    # The model request this search serves, so Butler can join the observation to its turn (S4).
    request_id: Id | None = None
    memory_tiers: tuple[SearchableMemoryTier, ...] | None = Field(default=None, min_length=1, max_length=3)

    @field_validator("memory_tiers")
    @classmethod
    def _unique(cls, value: tuple[SearchableMemoryTier, ...] | None) -> tuple[SearchableMemoryTier, ...] | None:
        if value is not None and len(set(value)) != len(value):
            raise ValueError("memoryTiers must be unique")
        return value


class MemoryItem(WireModel):
    id: Id
    snippet: str = Field(max_length=2000)
    source_ref: str = Field(min_length=1, max_length=256)
    sensitivity: Literal["normal", "sensitive"]
    title: str | None = Field(default=None, max_length=200)
    memory_tier: SearchableMemoryTier | None = None


class MemorySearchResult(WireModel):
    items: tuple[MemoryItem, ...] = Field(max_length=20)


class ToolProposeParams(WireModel):
    tool_call_id: Id
    name: str = Field(pattern=TOOL_NAME_PATTERN, max_length=64)
    arguments: dict[str, Any]
    request_id: Id | None = None


class ToolProposeResult(WireModel):
    status: Literal["executed", "awaiting_approval", "denied", "deduplicated"]
    output: dict[str, Any] | None


PARAMS_BY_METHOD: dict[Method, type[WireModel]] = {
    Method.HELLO: HelloParams,
    Method.PING: Empty,
    Method.GENERATE: GenerateParams,
    Method.STREAM: GenerateParams,
    Method.CANCEL: CancelParams,
    Method.SHUTDOWN: Empty,
    Method.CREDENTIALS_GET: CredentialsGetParams,
    Method.MEMORY_SEARCH: MemorySearchParams,
    Method.TOOL_PROPOSE: ToolProposeParams,
}
