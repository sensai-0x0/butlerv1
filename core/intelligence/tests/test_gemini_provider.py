"""Gemini adapter over a mocked HTTP transport. No live network."""

from __future__ import annotations

import json
from collections.abc import Callable

import httpx2
import pytest

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent, StructuredDelta, TextDelta, ToolCallDelta
from butler_runtime.api.messages import ModelRequest
from butler_runtime.providers.base import CallContext
from butler_runtime.providers.gemini import GeminiProvider, map_sdk_error
from butler_runtime.providers.gemini_mapping import build_request, finish_reason
from butler_runtime.providers.retry import RetryPolicy

PLACEHOLDER = "placeholder-not-a-real-credential"
TOOLS = [{"name": "notes.search_notes", "description": "Search notes", "inputSchema": {"type": "object"}}]
SCHEMA = {"type": "object", "properties": {"title": {"type": "string"}}, "required": ["title"]}


async def creds(provider: str) -> str:
    assert provider == "gemini"
    return PLACEHOLDER


CTX = CallContext(model="gemini-2.5-flash", max_output_tokens=500, credentials=creds)


def make_request(**extra) -> ModelRequest:
    return ModelRequest.model_validate({
        "requestId": "req-g", "modelProfile": "summarize.fast", "instructions": "Be brief.",
        "messages": [
            {"role": "user", "content": [{"type": "text", "text": "find notes"}]},
            {"role": "assistant", "content": [{"type": "tool_call", "id": "t0", "name": "notes.search_notes",
                                               "arguments": {"q": "a"}}]},
            {"role": "user", "content": [{"type": "tool_result", "toolCallId": "t0", "content": "[]",
                                          "isError": False}]},
        ], **extra})


def body(parts: list[dict], finish: str = "STOP") -> dict:
    return {"candidates": [{"content": {"role": "model", "parts": parts}, "finishReason": finish}],
            "usageMetadata": {"promptTokenCount": 9, "candidatesTokenCount": 4}, "modelVersion": "gemini-2.5-flash"}


class Recorder:
    def __init__(self, responder: Callable[[httpx2.Request, int], httpx2.Response]) -> None:
        self.requests: list[httpx2.Request] = []
        self._responder = responder

    def __call__(self, request: httpx2.Request) -> httpx2.Response:
        self.requests.append(request)
        return self._responder(request, len(self.requests))


async def no_sleep(_: float) -> None:
    return None


def provider_for(rec: Recorder, attempts: int = 3) -> GeminiProvider:
    return GeminiProvider(http_client=httpx2.AsyncClient(transport=httpx2.MockTransport(rec)),
                          retry=RetryPolicy(attempts=attempts), sleep=no_sleep)


def test_request_mapping_history_tools_schema() -> None:
    wire = build_request(make_request(tools=TOOLS, responseSchema=SCHEMA), CTX)
    assert wire.contents[1] == {"role": "model", "parts": [
        {"function_call": {"id": "t0", "name": "notes.search_notes", "args": {"q": "a"}}}]}
    assert wire.contents[2]["parts"][0]["function_response"] == {"id": "t0", "name": "notes.search_notes",
                                                                  "response": {"output": "[]"}}
    assert wire.config["system_instruction"] == "Be brief." and wire.config["max_output_tokens"] == 500
    assert wire.config["response_json_schema"] == SCHEMA and wire.config["response_mime_type"] == "application/json"
    assert wire.config["automatic_function_calling"] == {"disable": True}


def test_tool_result_without_call_is_rejected() -> None:
    bad = ModelRequest.model_validate({"requestId": "r", "modelProfile": "chat.default", "messages": [
        {"role": "user", "content": [{"type": "tool_result", "toolCallId": "nope", "content": "x", "isError": True}]}]})
    with pytest.raises(RuntimeFault):
        build_request(bad, CTX)


@pytest.mark.parametrize(("raw", "expected"), [("STOP", "stop"), ("MAX_TOKENS", "length"), ("SAFETY", "refusal"),
                                               (None, "stop"), ("OTHER", "stop")])
def test_finish_reason_mapping(raw, expected) -> None:
    assert finish_reason(raw) == expected


async def test_generate_text_tools_and_key_header() -> None:
    rec = Recorder(lambda r, n: httpx2.Response(200, json=body(
        [{"text": "Hi"}, {"functionCall": {"name": "notes.search_notes", "args": {"q": "x"}}}])))
    response = await provider_for(rec).generate(make_request(tools=TOOLS), CTX)
    assert response.content == "Hi" and response.finish_reason == "tool_use"
    assert response.tool_calls[0].name == "notes.search_notes" and response.tool_calls[0].id == "call-1"
    assert response.usage.input_tokens == 9 and response.provider == "gemini"
    request = rec.requests[0]
    assert request.headers["x-goog-api-key"] == PLACEHOLDER
    assert PLACEHOLDER not in request.content.decode()
    assert "generateContent" in str(request.url)


async def test_generate_rejects_unoffered_tool_and_validates_structured() -> None:
    rogue_body = body([{"functionCall": {"name": "shell.exec", "args": {}}}])
    rogue = Recorder(lambda r, n: httpx2.Response(200, json=rogue_body))
    with pytest.raises(RuntimeFault) as info:
        await provider_for(rogue).generate(make_request(tools=TOOLS), CTX)
    assert info.value.code is ErrorCode.SCHEMA_VIOLATION
    ok = Recorder(lambda r, n: httpx2.Response(200, json=body([{"text": '{"title":"T"}'}])))
    structured = await provider_for(ok).generate(make_request(responseSchema=SCHEMA), CTX)
    assert structured.structured_output == {"title": "T"}


@pytest.mark.parametrize(("status", "message", "code", "attempts"), [
    (400, "API key not valid. Please pass a valid API key.", ErrorCode.PROVIDER_AUTH, 1),
    (403, "Permission denied", ErrorCode.PROVIDER_AUTH, 1),
    (400, "Invalid argument", ErrorCode.INVALID_REQUEST, 1),
    (429, "Resource exhausted", ErrorCode.PROVIDER_RATE_LIMITED, 3),
    (503, "Unavailable", ErrorCode.PROVIDER_UNAVAILABLE, 3),
])
async def test_error_mapping_and_retries(status, message, code, attempts) -> None:
    rec = Recorder(lambda r, n: httpx2.Response(status, json={"error": {"code": status, "message": message,
                                                                         "status": "X"}}))
    with pytest.raises(RuntimeFault) as info:
        await provider_for(rec).generate(make_request(), CTX)
    assert info.value.code is code and len(rec.requests) == attempts
    assert "API key" not in info.value.message


def sse(chunks: list[dict]) -> bytes:
    return "".join(f"data: {json.dumps(c)}\r\n\r\n" for c in chunks).encode()


async def test_stream_text_structured_and_tool_deltas() -> None:
    chunks = [{"candidates": [{"content": {"role": "model", "parts": [{"text": "Hel"}]}}]},
              {"candidates": [{"content": {"role": "model", "parts": [
                  {"text": "lo"}, {"functionCall": {"name": "notes.search_notes", "args": {"q": "x"}}},
                  {"functionCall": {"name": "shell.exec", "args": {}}}]}, "finishReason": "STOP"}],
               "usageMetadata": {"promptTokenCount": 3, "candidatesTokenCount": 2}}]
    stream_headers = {"content-type": "text/event-stream"}
    rec = Recorder(lambda r, n: httpx2.Response(200, content=sse(chunks), headers=stream_headers))
    events = []
    with pytest.raises(RuntimeFault):  # the unoffered call fails the final response
        async for event in provider_for(rec).stream(make_request(tools=TOOLS), CTX):
            events.append(event)
    assert "".join(e.text for e in events if isinstance(e, TextDelta)) == "Hello"
    assert [e.name for e in events if isinstance(e, ToolCallDelta)] == ["notes.search_notes"]
    good = [{"candidates": [{"content": {"role": "model", "parts": [{"text": '{"title":'}]}}]},
            {"candidates": [{"content": {"role": "model", "parts": [{"text": '"T"}'}]}, "finishReason": "STOP"}]}]
    rec2 = Recorder(lambda r, n: httpx2.Response(200, content=sse(good), headers={"content-type": "text/event-stream"}))
    events2 = [e async for e in provider_for(rec2).stream(make_request(responseSchema=SCHEMA), CTX)]
    assert [e.json_delta for e in events2 if isinstance(e, StructuredDelta)] == ['{"title":', '"T"}']
    assert isinstance(events2[-1], DoneEvent) and events2[-1].response.structured_output == {"title": "T"}


async def test_stream_retries_before_first_event() -> None:
    good = [{"candidates": [{"content": {"role": "model", "parts": [{"text": "ok"}]}, "finishReason": "STOP"}]}]

    def responder(r, n):
        if n == 1:
            return httpx2.Response(503, json={"error": {"code": 503, "message": "busy", "status": "UNAVAILABLE"}})
        return httpx2.Response(200, content=sse(good), headers={"content-type": "text/event-stream"})

    rec = Recorder(responder)
    events = [e async for e in provider_for(rec).stream(make_request(), CTX)]
    assert events[-1].response.content == "ok" and len(rec.requests) == 2


async def test_missing_key_and_transport_errors() -> None:
    async def none(_: str) -> str:
        raise LookupError("no key")

    rec = Recorder(lambda r, n: httpx2.Response(200, json=body([])))
    with pytest.raises(RuntimeFault) as info:
        await provider_for(rec).generate(make_request(), CallContext(model="m", max_output_tokens=5, credentials=none))
    assert info.value.code is ErrorCode.PROVIDER_AUTH and rec.requests == []
    assert map_sdk_error(httpx2.ConnectError("down")).code is ErrorCode.PROVIDER_UNAVAILABLE
    assert map_sdk_error(httpx2.ReadTimeout("slow")).code is ErrorCode.TIMEOUT
    assert map_sdk_error(ValueError()).code is ErrorCode.INTERNAL
    assert GeminiProvider().capabilities("gemini-2.5-flash").context_window == 1_048_576
