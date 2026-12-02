"""Pure mapping between Butler's ModelRequest/ModelResponse and the Gemini generateContent API.

Plain dicts only (the SDK accepts its *Dict TypedDicts), so every rule is unit-testable offline.
"""

from __future__ import annotations

import json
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

PROVIDER = "gemini"

_FINISH: dict[str, FinishReason] = {
    "STOP": "stop",
    "MAX_TOKENS": "length",
    "SAFETY": "refusal",
    "RECITATION": "refusal",
    "PROHIBITED_CONTENT": "refusal",
    "BLOCKLIST": "refusal",
    "SPII": "refusal",
}


@dataclass(frozen=True)
class GeminiWire:
    model: str
    contents: list[dict[str, Any]]
    config: dict[str, Any]
    tool_names: frozenset[str]


def _tool_names_by_call_id(request: ModelRequest) -> dict[str, str]:
    return {p.id: p.name for m in request.messages for p in m.content if isinstance(p, ToolCallPart)}


def _part(part: TextPart | ToolCallPart | ToolResultPart, names: dict[str, str]) -> dict[str, Any]:
    if isinstance(part, TextPart):
        return {"text": part.text}
    if isinstance(part, ToolCallPart):
        return {"function_call": {"id": part.id, "name": part.name, "args": part.arguments}}
    name = names.get(part.tool_call_id)
    if name is None:
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, "A tool result has no matching tool call.")
    key = "error" if part.is_error else "output"
    return {"function_response": {"id": part.tool_call_id, "name": name, "response": {key: part.content}}}


def build_request(request: ModelRequest, ctx: CallContext) -> GeminiWire:
    names = _tool_names_by_call_id(request)
    contents = [
        {"role": "user" if m.role == "user" else "model", "parts": [_part(p, names) for p in m.content]}
        for m in request.messages
    ]
    config: dict[str, Any] = {"max_output_tokens": ctx.max_output_tokens}
    if request.instructions:
        config["system_instruction"] = request.instructions
    if request.response_schema is not None:
        check_schema(request.response_schema)
        config["response_mime_type"] = "application/json"
        config["response_json_schema"] = request.response_schema
    tools = request.tools or ()
    if tools:
        config["tools"] = [{"function_declarations": [
            {"name": t.name, "description": t.description, "parameters_json_schema": t.input_schema} for t in tools
        ]}]
        config["automatic_function_calling"] = {"disable": True}  # Butler executes tools, never the SDK
    return GeminiWire(model=ctx.model, contents=contents, config=config, tool_names=frozenset(t.name for t in tools))


def _get(obj: Any, *names: str, default: Any = None) -> Any:
    for name in names:
        value = obj.get(name) if isinstance(obj, dict) else getattr(obj, name, None)
        if value is not None:
            return value
    return default


def finish_reason(raw: Any) -> FinishReason:
    name = getattr(raw, "name", None) or (str(raw) if raw is not None else "STOP")
    return _FINISH.get(name.upper(), "stop")


def map_usage(usage: Any) -> Usage:
    return Usage(
        input_tokens=_get(usage, "prompt_token_count", "promptTokenCount", default=0) or 0,
        output_tokens=_get(usage, "candidates_token_count", "candidatesTokenCount", default=0) or 0,
        cache_read_tokens=_get(usage, "cached_content_token_count", "cachedContentTokenCount"),
    )


def candidate_parts(response: Any) -> tuple[list[Any], Any]:
    candidates = _get(response, "candidates", default=[]) or []
    if not candidates:
        return [], None
    first = candidates[0]
    content = _get(first, "content")
    return list(_get(content, "parts", default=[]) or []) if content is not None else [], _get(first, "finish_reason")


def map_response(text: str, calls: list[tuple[str | None, str, Any]], finish: FinishReason, usage: Usage,
                 model: str, request: ModelRequest, wire: GeminiWire) -> ModelResponse:
    proposals: list[ToolCallProposal] = []
    for index, (call_id, name, args) in enumerate(calls):
        if name not in wire.tool_names or not isinstance(args, dict):
            raise RuntimeFault(ErrorCode.SCHEMA_VIOLATION, "The model proposed a tool it was not offered.")
        proposals.append(ToolCallProposal(id=call_id or f"call-{index + 1}", name=name, arguments=args))
    if proposals and finish == "stop":
        finish = "tool_use"
    content: str | None = text or None
    structured = None
    if request.response_schema is not None and finish != "refusal":
        structured = validate_structured(content, request.response_schema)
        content = None
    if finish in ("length", "refusal"):
        proposals = []
    return ModelResponse(
        request_id=request.request_id, content=content, structured_output=structured, tool_calls=tuple(proposals),
        finish_reason=finish, usage=usage, provider=PROVIDER, model=model,
    )


def split_parts(parts: list[Any]) -> tuple[str, list[tuple[str | None, str, Any]]]:
    """Text (thought parts excluded) and function calls from one response or stream chunk."""
    texts: list[str] = []
    calls: list[tuple[str | None, str, Any]] = []
    for part in parts:
        if _get(part, "thought"):
            continue
        call = _get(part, "function_call", "functionCall")
        if call is not None:
            args = _get(call, "args", default={})
            if isinstance(args, str):
                args = json.loads(args)
            calls.append((_get(call, "id"), _get(call, "name", default=""), dict(args)))
            continue
        text = _get(part, "text")
        if text:
            texts.append(text)
    return "".join(texts), calls
