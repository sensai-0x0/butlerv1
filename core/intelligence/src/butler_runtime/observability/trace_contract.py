"""Validated LangSmith metadata shared with `shared/schemas/runtime/ModelTraceMetadata.schema.json`.

The record stays snake_case because it is a developer-observability contract, not a runtime wire
message. `to_langsmith()` converts UUIDs and datetimes to JSON-safe scalar values accepted as run
metadata by the LangSmith SDK.
"""

from __future__ import annotations

from datetime import datetime
from typing import Any, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field


class ModelTraceMetadata(BaseModel):
    model_config = ConfigDict(frozen=True, extra="forbid")

    schema_version: Literal[1] = 1
    tx_id: UUID
    occurred_at: datetime
    request_id: str = Field(min_length=1, max_length=128)
    session_id: str | None = Field(default=None, max_length=128)
    method: Literal["generate", "stream"]
    profile: str = Field(pattern=r"^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$", max_length=64)
    provider: str = Field(pattern=r"^[a-z][a-z0-9_-]{0,31}$")
    model: str = Field(min_length=1, max_length=128)
    tier: Literal["fast", "standard", "deep"] | None = None
    effort: Literal["low", "medium", "high"] | None = None
    max_output_tokens: int | None = Field(default=None, ge=1, le=128_000)
    route_reasons: tuple[str, ...] | None = None
    prompt_version: str | None = Field(default=None, max_length=64)
    context_ref_ids: tuple[str, ...] | None = Field(default=None, max_length=64)
    runtime_version: str = Field(min_length=1, max_length=64)
    content_included: bool
    content: dict[str, Any] | None = None
    ls_provider: str = Field(pattern=r"^[a-z][a-z0-9_-]{0,31}$")
    ls_model_name: str = Field(min_length=1, max_length=128)

    def to_langsmith(self) -> dict[str, Any]:
        """JSON-safe metadata with unset optional fields omitted."""
        return self.model_dump(mode="json", exclude_none=True)
