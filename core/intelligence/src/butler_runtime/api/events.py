"""Streaming event union (shared/schemas/runtime/ModelEvent.schema.json)."""

from __future__ import annotations

from typing import Annotated, Any, Literal

from pydantic import Field, TypeAdapter

from butler_runtime.api.base import WireModel
from butler_runtime.api.errors import RuntimeErrorModel
from butler_runtime.api.messages import TOOL_NAME_PATTERN, ModelResponse, Usage


class TextDelta(WireModel):
    type: Literal["text_delta"] = "text_delta"
    text: str


class ToolCallDelta(WireModel):
    type: Literal["tool_call_delta"] = "tool_call_delta"
    tool_call_id: str = Field(min_length=1, max_length=128)
    name: str | None = Field(default=None, pattern=TOOL_NAME_PATTERN, max_length=64)
    arguments_delta: str


class StructuredDelta(WireModel):
    type: Literal["structured_delta"] = "structured_delta"
    json_delta: str


class UsageEvent(WireModel):
    type: Literal["usage"] = "usage"
    usage: Usage


class DoneEvent(WireModel):
    type: Literal["done"] = "done"
    response: ModelResponse

    def to_wire(self) -> dict[str, Any]:
        return {"type": "done", "response": self.response.to_wire()}


class ErrorEvent(WireModel):
    type: Literal["error"] = "error"
    error: RuntimeErrorModel


ModelEvent = Annotated[
    TextDelta | ToolCallDelta | StructuredDelta | UsageEvent | DoneEvent | ErrorEvent,
    Field(discriminator="type"),
]

MODEL_EVENT_ADAPTER: TypeAdapter[ModelEvent] = TypeAdapter(ModelEvent)
