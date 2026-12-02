"""Pure mapping between Butler's ModelRequest/ModelResponse and the Claude Messages API.

No network and no SDK client here, so every rule is unit-testable.
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.messages import (
    FinishReason,
    ModelRequest,
    ModelResponse,
    TextPart,
    ToolCallPart,
    ToolCallProposal,
    ToolResultPart,
    Usage,
)
from butler_runtime.providers.base import CallContext
from butler_runtime.providers.structured import check_schema, validate_structured

PROVIDER = "anthropic"
# Server-side refusal fallback (opt-in): on a policy decline the API re-runs the request on a
# fallback model chosen by refusal category. "default" avoids maintaining a model list.
FALLBACK_BETA = "server-side-fallback-2026-07-01"
FALLBACK_MODE = "default"

_STOP_REASONS: dict[str, FinishReason] = {
    "end_turn": "stop",
    "stop_sequence": "stop",
    "pause_turn": "stop",
    "max_tokens": "length",
    "tool_use": "tool_use",
    "refusal": "refusal",
}


def encode_tool_name(name: str) -> str:
    """Claude tool names allow [a-zA-Z0-9_-]; Butler names are dotted (memory.search)."""
    return name.replace(".", "--")


def decode_tool_name(wire: str) -> str:
    return wire.replace("--", ".")


@dataclass(frozen=True)
class WireRequest:
    params: dict[str, Any]
    tool_names: frozenset[str]


def _content_block(part: TextPart | ToolCallPart | ToolResultPart) -> dict[str, Any]:
    if isinstance(part, TextPart):
        return {"type": "text", "text": part.text}
    if isinstance(part, ToolCallPart):
        return {"type": "tool_use", "id": part.id, "name": encode_tool_name(part.name), "input": part.arguments}
    return {"type": "tool_result", "tool_use_id": part.tool_call_id, "content": part.content, "is_error": part.is_error}


def build_params(request: ModelRequest, ctx: CallContext, *, streaming: bool) -> WireRequest:
    params: dict[str, Any] = {
        "model": ctx.model,
        "max_tokens": ctx.max_output_tokens,
        "messages": [
            {"role": m.role, "content": [_content_block(p) for p in m.content]} for m in request.messages
        ],
        "betas": [FALLBACK_BETA],
        "fallbacks": FALLBACK_MODE,
    }
    if request.instructions:
        params["system"] = request.instructions
    output_config: dict[str, Any] = {}
    if ctx.effort is not None:
        output_config["effort"] = ctx.effort
    if request.response_schema is not None:
        check_schema(request.response_schema)
        output_config["format"] = {"type": "json_schema", "schema": request.response_schema}
    if output_config:
        params["output_config"] = output_config
    tools = request.tools or ()
    if tools:
        params["tools"] = [
            {
                "name": encode_tool_name(t.name),
                "description": t.description,
                "input_schema": t.input_schema,
                # Stream tool inputs as generated; the gate in Swift validates them before any effect.
                **({"eager_input_streaming": True} if streaming else {}),
            }
            for t in tools
        ]
    return WireRequest(params=params, tool_names=frozenset(t.name for t in tools))


def _attr(obj: Any, name: str, default: Any = None) -> Any:
    return obj.get(name, default) if isinstance(obj, dict) else getattr(obj, name, default)


def map_usage(usage: Any) -> Usage:
    return Usage(
        input_tokens=_attr(usage, "input_tokens", 0) or 0,
        output_tokens=_attr(usage, "output_tokens", 0) or 0,
        cache_read_tokens=_attr(usage, "cache_read_input_tokens"),
        cache_write_tokens=_attr(usage, "cache_creation_input_tokens"),
    )


def map_response(message: Any, request: ModelRequest, wire: WireRequest) -> ModelResponse:
    finish = _STOP_REASONS.get(_attr(message, "stop_reason") or "end_turn", "stop")
    texts: list[str] = []
    calls: list[ToolCallProposal] = []
    for block in _attr(message, "content", []) or []:
        kind = _attr(block, "type")
        if kind == "text":
            texts.append(_attr(block, "text", ""))
        elif kind == "tool_use":
            name = decode_tool_name(_attr(block, "name", ""))
            arguments = _attr(block, "input")
            if name not in wire.tool_names or not isinstance(arguments, dict):
                raise RuntimeFault(ErrorCode.SCHEMA_VIOLATION, "The model proposed a tool it was not offered.")
            calls.append(ToolCallProposal(id=_attr(block, "id"), name=name, arguments=arguments))
    content = "".join(texts) or None
    structured = None
    if request.response_schema is not None and finish != "refusal":
        structured = validate_structured(content, request.response_schema)
        content = None
    if finish in ("length", "refusal"):
        calls = []  # a truncated or declined turn never proposes actions
    return ModelResponse(
        request_id=request.request_id,
        content=content,
        structured_output=structured,
        tool_calls=tuple(calls),
        finish_reason=finish,
        usage=map_usage(_attr(message, "usage", {})),
        provider=PROVIDER,
        model=_attr(message, "model") or "unknown",
    )
