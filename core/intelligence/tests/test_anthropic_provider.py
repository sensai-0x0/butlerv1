"""Anthropic adapter over a mocked HTTP transport. No live network."""

from __future__ import annotations

import json
from collections.abc import Callable

import httpx2
import pytest

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent, StructuredDelta, TextDelta, ToolCallDelta, UsageEvent
from butler_runtime.api.messages import ModelRequest
from butler_runtime.providers.anthropic import AnthropicProvider, map_sdk_error
from butler_runtime.providers.anthropic_mapping import (
    FALLBACK_BETA,
    build_params,
    decode_tool_name,
    encode_tool_name,
    map_response,
)
from butler_runtime.providers.base import CallContext
from butler_runtime.providers.retry import RetryPolicy

FAKE_KEY = "unit-test-placeholder-credential"
SCHEMA = {"type": "object", "properties": {"title": {"type": "string"}}, "required": ["title"],
          "additionalProperties": False}
TOOLS = [{"name": "memory.search", "description": "Search memory", "inputSchema": {"type": "object"}}]


async def creds(provider: str) -> str:
    assert provider == "anthropic"
    return FAKE_KEY


CTX = CallContext(model="claude-opus-5-5", max_output_tokens=1000, effort="medium", credentials=creds)


def make_request(**extra) -> ModelRequest:
    return ModelRequest.model_validate({
        "requestId": "req-1",
        "modelProfile": "chat.default",
        "instructions": "Be brief.",
        "messages": [
            {"role": "user", "content": [{"type": "text", "text": "find my notes"}]},
            {"role": "assistant", "content": [{"type": "tool_call", "id": "t0", "name": "memory.search",
                                               "arguments": {"q": "a"}}]},
            {"role": "user", "content": [{"type": "tool_result", "toolCallId": "t0", "content": "[]",
                                          "isError": False}]},
        ],
        **extra,
    })


def message_json(content: list[dict], stop_reason: str | None = "end_turn") -> dict:
    return {
        "id": "msg_1", "type": "message", "role": "assistant", "model": "claude-opus-5-5",
        "content": content, "stop_reason": stop_reason, "stop_sequence": None,
        "usage": {"input_tokens": 11, "output_tokens": 7, "cache_read_input_tokens": 2,
                  "cache_creation_input_tokens": 0},
    }


def sse(events: list[tuple[str, dict]]) -> bytes:
    return "".join(f"event: {name}\ndata: {json.dumps(data)}\n\n" for name, data in events).encode()


def stream_events(blocks: list[tuple[dict, list[dict]]], stop_reason: str = "end_turn") -> bytes:
    start = message_json([], stop_reason=None)
    start["usage"] = {"input_tokens": 11, "output_tokens": 1}
    events: list[tuple[str, dict]] = [("message_start", {"type": "message_start", "message": start})]
    for index, (block, deltas) in enumerate(blocks):
        events.append(("content_block_start", {"type": "content_block_start", "index": index,
                                               "content_block": block}))
        events += [("content_block_delta", {"type": "content_block_delta", "index": index, "delta": d})
                   for d in deltas]
        events.append(("content_block_stop", {"type": "content_block_stop", "index": index}))
    events.append(("message_delta", {"type": "message_delta", "delta": {"stop_reason": stop_reason,
                                     "stop_sequence": None}, "usage": {"output_tokens": 7}}))
    events.append(("message_stop", {"type": "message_stop"}))
    return sse(events)


class Recorder:
    def __init__(self, responder: Callable[[httpx2.Request, int], httpx2.Response]) -> None:
        self.requests: list[httpx2.Request] = []
        self._responder = responder

    def __call__(self, request: httpx2.Request) -> httpx2.Response:
        self.requests.append(request)
        return self._responder(request, len(self.requests))

    def body(self, i: int = 0) -> dict:
        return json.loads(self.requests[i].content)


async def no_sleep(_: float) -> None:
    return None


def provider_for(recorder: Recorder, attempts: int = 3) -> AnthropicProvider:
    client = httpx2.AsyncClient(transport=httpx2.MockTransport(recorder))
    return AnthropicProvider(http_client=client, retry=RetryPolicy(attempts=attempts), sleep=no_sleep)


async def collect(stream) -> list:
    return [e async for e in stream]


SSE = {"content-type": "text/event-stream"}


# --- mapping -------------------------------------------------------------------------------


def test_tool_names_round_trip() -> None:
    assert encode_tool_name("memory.search") == "memory--search"
    assert decode_tool_name("memory--search") == "memory.search"


def test_build_params_maps_history_tools_schema_and_fallbacks() -> None:
    wire = build_params(make_request(tools=TOOLS, responseSchema=SCHEMA), CTX, streaming=True)
    p = wire.params
    assert p["model"] == "claude-opus-5-5" and p["max_tokens"] == 1000 and p["system"] == "Be brief."
    assert p["messages"][1]["content"][0] == {"type": "tool_use", "id": "t0", "name": "memory--search",
                                             "input": {"q": "a"}}
    assert p["messages"][2]["content"][0]["tool_use_id"] == "t0"
    assert p["tools"][0]["name"] == "memory--search" and p["tools"][0]["eager_input_streaming"] is True
    assert p["output_config"] == {"effort": "medium", "format": {"type": "json_schema", "schema": SCHEMA}}
    assert p["betas"] == [FALLBACK_BETA] and p["fallbacks"] == "default"
    assert "temperature" not in p and "thinking" not in p
    plain = build_params(make_request(tools=TOOLS), CTX, streaming=False).params
    assert "eager_input_streaming" not in plain["tools"][0]


def test_map_response_drops_tool_calls_on_truncation_and_rejects_unoffered_tools() -> None:
    request = make_request(tools=TOOLS)
    wire = build_params(request, CTX, streaming=False)
    truncated = message_json([{"type": "tool_use", "id": "t1", "name": "memory--search", "input": {}}],
                             stop_reason="max_tokens")
    assert map_response(truncated, request, wire).tool_calls == ()
    rogue = message_json([{"type": "tool_use", "id": "t1", "name": "email--send", "input": {}}], "tool_use")
    with pytest.raises(RuntimeFault) as info:
        map_response(rogue, request, wire)
    assert info.value.code is ErrorCode.SCHEMA_VIOLATION


def test_map_response_refusal_has_no_structured_output() -> None:
    request = make_request(responseSchema=SCHEMA)
    wire = build_params(request, CTX, streaming=False)
    response = map_response(message_json([], stop_reason="refusal"), request, wire)
    assert response.finish_reason == "refusal" and response.structured_output is None


# --- generate ------------------------------------------------------------------------------


async def test_generate_success_maps_text_usage_and_sends_key_only_in_header() -> None:
    rec = Recorder(lambda r, n: httpx2.Response(200, json=message_json([{"type": "text", "text": "Hi"}])))
    response = await provider_for(rec).generate(make_request(), CTX)
    assert response.content == "Hi" and response.finish_reason == "stop"
    assert response.usage.input_tokens == 11 and response.usage.cache_read_tokens == 2
    request = rec.requests[0]
    assert request.headers["authorization"] == f"Bearer {FAKE_KEY}"  # SDK 2.x sends keys as a bearer token
    assert FAKE_KEY not in request.content.decode()
    assert FALLBACK_BETA in request.headers.get("anthropic-beta", "")


async def test_generate_tool_use_is_a_proposal() -> None:
    rec = Recorder(lambda r, n: httpx2.Response(200, json=message_json(
        [{"type": "tool_use", "id": "t1", "name": "memory--search", "input": {"q": "x"}}], "tool_use")))
    response = await provider_for(rec).generate(make_request(tools=TOOLS), CTX)
    assert response.finish_reason == "tool_use"
    assert response.tool_calls[0].name == "memory.search"


async def test_generate_structured_output_validated_and_violation_typed() -> None:
    ok = Recorder(lambda r, n: httpx2.Response(200, json=message_json([{"type": "text", "text": '{"title":"T"}'}])))
    response = await provider_for(ok).generate(make_request(responseSchema=SCHEMA), CTX)
    assert response.structured_output == {"title": "T"}
    bad = Recorder(lambda r, n: httpx2.Response(200, json=message_json([{"type": "text", "text": '{"x":1}'}])))
    with pytest.raises(RuntimeFault) as info:
        await provider_for(bad).generate(make_request(responseSchema=SCHEMA), CTX)
    assert info.value.code is ErrorCode.SCHEMA_VIOLATION


def error_body(kind: str) -> dict:
    return {"type": "error", "error": {"type": kind, "message": "echo of user content must not leak"}}


@pytest.mark.parametrize(("status", "kind", "code", "attempts"), [
    (401, "authentication_error", ErrorCode.PROVIDER_AUTH, 1),
    (403, "permission_error", ErrorCode.PROVIDER_AUTH, 1),
    (400, "invalid_request_error", ErrorCode.INVALID_REQUEST, 1),
    (429, "rate_limit_error", ErrorCode.PROVIDER_RATE_LIMITED, 3),
    (529, "overloaded_error", ErrorCode.PROVIDER_UNAVAILABLE, 3),
    (500, "api_error", ErrorCode.PROVIDER_UNAVAILABLE, 3),
])
async def test_generate_error_mapping_and_bounded_retries(status, kind, code, attempts) -> None:
    rec = Recorder(lambda r, n: httpx2.Response(status, json=error_body(kind), headers={"retry-after": "1"}))
    with pytest.raises(RuntimeFault) as info:
        await provider_for(rec).generate(make_request(), CTX)
    assert info.value.code is code
    assert len(rec.requests) == attempts
    assert "echo" not in info.value.message


async def test_generate_retries_then_succeeds() -> None:
    def responder(r, n):
        if n == 1:
            return httpx2.Response(429, json=error_body("rate_limit_error"))
        return httpx2.Response(200, json=message_json([{"type": "text", "text": "ok"}]))

    rec = Recorder(responder)
    assert (await provider_for(rec).generate(make_request(), CTX)).content == "ok"
    assert len(rec.requests) == 2


async def test_connection_error_maps_to_unavailable() -> None:
    def boom(request):
        raise httpx2.ConnectError("down", request=request)

    client = httpx2.AsyncClient(transport=httpx2.MockTransport(boom))
    provider = AnthropicProvider(http_client=client, retry=RetryPolicy(attempts=1), sleep=no_sleep)
    with pytest.raises(RuntimeFault) as info:
        await provider.generate(make_request(), CTX)
    assert info.value.code is ErrorCode.PROVIDER_UNAVAILABLE


async def test_missing_credentials_is_provider_auth() -> None:
    async def none(_: str) -> str:
        raise LookupError("no key")

    rec = Recorder(lambda r, n: httpx2.Response(200, json=message_json([])))
    ctx = CallContext(model="claude-opus-5-5", max_output_tokens=10, credentials=none)
    with pytest.raises(RuntimeFault) as info:
        await provider_for(rec).generate(make_request(), ctx)
    assert info.value.code is ErrorCode.PROVIDER_AUTH
    assert rec.requests == []


def test_unknown_exception_maps_to_internal() -> None:
    assert map_sdk_error(ValueError("x")).code is ErrorCode.INTERNAL


# --- stream --------------------------------------------------------------------------------


async def test_stream_text_tool_and_done() -> None:
    body = stream_events([
        ({"type": "text", "text": ""}, [{"type": "text_delta", "text": "Hel"}, {"type": "text_delta", "text": "lo"}]),
        ({"type": "tool_use", "id": "t1", "name": "memory--search", "input": {}},
         [{"type": "input_json_delta", "partial_json": '{"q": '},
          {"type": "input_json_delta", "partial_json": '"x"}'}]),
    ], stop_reason="tool_use")
    rec = Recorder(lambda r, n: httpx2.Response(200, content=body, headers=SSE))
    events = await collect(provider_for(rec).stream(make_request(tools=TOOLS), CTX))
    assert "".join(e.text for e in events if isinstance(e, TextDelta)) == "Hello"
    tool_deltas = [e for e in events if isinstance(e, ToolCallDelta)]
    assert tool_deltas[0].name == "memory.search"
    assert "".join(d.arguments_delta for d in tool_deltas) == '{"q": "x"}'
    assert isinstance(events[-2], UsageEvent)
    done = events[-1]
    assert isinstance(done, DoneEvent)
    assert done.response.content == "Hello"
    assert done.response.tool_calls[0].arguments == {"q": "x"}
    assert rec.body()["stream"] is True


async def test_stream_structured_emits_structured_deltas() -> None:
    body = stream_events([({"type": "text", "text": ""}, [{"type": "text_delta", "text": '{"title":'},
                                                         {"type": "text_delta", "text": '"T"}'}])])
    rec = Recorder(lambda r, n: httpx2.Response(200, content=body, headers=SSE))
    events = await collect(provider_for(rec).stream(make_request(responseSchema=SCHEMA), CTX))
    assert [e.json_delta for e in events if isinstance(e, StructuredDelta)] == ['{"title":', '"T"}']
    assert events[-1].response.structured_output == {"title": "T"}


async def test_stream_retries_before_first_event_only() -> None:
    ok_body = stream_events([({"type": "text", "text": ""}, [{"type": "text_delta", "text": "ok"}])])

    def responder(r, n):
        if n == 1:
            return httpx2.Response(503, json=error_body("api_error"))
        return httpx2.Response(200, content=ok_body, headers=SSE)

    rec = Recorder(responder)
    events = await collect(provider_for(rec).stream(make_request(), CTX))
    assert events[-1].response.content == "ok" and len(rec.requests) == 2


async def test_stream_auth_error_is_not_retried() -> None:
    rec = Recorder(lambda r, n: httpx2.Response(401, json=error_body("authentication_error")))
    with pytest.raises(RuntimeFault) as info:
        await collect(provider_for(rec).stream(make_request(), CTX))
    assert info.value.code is ErrorCode.PROVIDER_AUTH and len(rec.requests) == 1


def test_capabilities_reports_known_and_unknown_models() -> None:
    provider = AnthropicProvider()
    assert provider.capabilities("claude-opus-5-5").context_window == 1_000_000
    assert provider.capabilities("claude-future").context_window is None
