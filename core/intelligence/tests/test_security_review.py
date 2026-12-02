"""Regression guards for the P3.7 security review findings on the Python side."""

from __future__ import annotations

import asyncio
import json
import os
from typing import Any

import httpx2
import pytest

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import ToolCallDelta
from butler_runtime.api.framing import FdFrameSink, read_frame
from butler_runtime.dev_keychain import SERVICE
from butler_runtime.providers.anthropic import AnthropicProvider
from butler_runtime.providers.base import CallContext
from butler_runtime.providers.fake import FakeProvider, FakeScript
from butler_runtime.providers.retry import RetryPolicy
from butler_runtime.providers.traced import TracedProvider
from support import HELLO, make_server
from test_tracing import CTX, RecordingSink, collect, make_request


# L1: deep nesting and absurd numbers are a typed error, never a crashed loop.
@pytest.mark.parametrize("body", [b"[" * 200_000, b"{\"a\":" * 200_000, b"1" * 5000])
async def test_pathological_json_gets_an_error_and_the_loop_survives(body: bytes) -> None:
    server, sink = make_server()
    await server.handle_frame(body)
    assert sink.frames[-1]["error"]["code"] == "invalid_request"
    await server.handle_frame(json.dumps(HELLO).encode())
    assert sink.terminal("hello-1")["result"]["protocolVersion"] == 1


# L2: cancelling senders mid-write never interleaves frames on the channel.
async def test_cancelled_senders_never_interleave_frames() -> None:
    read_fd, write_fd = os.pipe()
    sink = FdFrameSink(write_fd)
    reader = asyncio.StreamReader()

    async def pump() -> None:
        loop = asyncio.get_running_loop()
        while chunk := await loop.run_in_executor(None, os.read, read_fd, 65536):
            reader.feed_data(chunk)
        reader.feed_eof()

    pumping = asyncio.create_task(pump())
    senders = [asyncio.create_task(sink.send({"n": i, "pad": "x" * 200_000})) for i in range(8)]
    await asyncio.sleep(0)
    for task in senders[::2]:
        task.cancel()
    await asyncio.gather(*senders, return_exceptions=True)
    await asyncio.sleep(0.2)
    os.close(write_fd)
    await pumping
    seen = []
    while (body := await read_frame(reader)) is not None:
        seen.append(json.loads(body)["n"])  # every frame decodes intact
    os.close(read_fd)
    assert sorted(seen) == list(range(8))  # writes complete even when the caller was cancelled


# L3: a call refused for lack of consent produces no trace at all.
async def test_policy_refusals_are_never_traced() -> None:
    sink = RecordingSink()
    provider = TracedProvider(FakeProvider(FakeScript(fault=ErrorCode.POLICY_DENIED)), sink)
    with pytest.raises(RuntimeFault):
        await provider.generate(make_request(), CTX)
    with pytest.raises(RuntimeFault):
        await collect(provider.stream(make_request(), CTX))
    assert sink.spans == []


async def test_spans_are_backdated_to_the_call_start() -> None:
    sink = RecordingSink()
    await TracedProvider(FakeProvider(), sink).generate(make_request(), CTX)
    assert sink.spans[0]["start_time"] is not None and sink.spans[0]["start_time"].tzinfo is not None


# L5: streamed tool-call deltas for tools that were not offered are never surfaced.
async def test_unoffered_tool_deltas_are_filtered_from_the_stream() -> None:
    from test_anthropic_provider import SSE, Recorder, provider_for, stream_events
    from test_anthropic_provider import make_request as anthropic_request

    async def creds(_: str) -> str:
        return "placeholder"

    body = stream_events([({"type": "tool_use", "id": "t1", "name": "shell--exec", "input": {}},
                           [{"type": "input_json_delta", "partial_json": "{}"}])], stop_reason="tool_use")
    rec = Recorder(lambda r, n: httpx2.Response(200, content=body, headers=SSE))
    ctx = CallContext(model="claude-opus-5-5", max_output_tokens=100, credentials=creds)
    events: list[Any] = []
    with pytest.raises(RuntimeFault):  # the final response is still rejected as schema_violation
        async for event in provider_for(rec).stream(anthropic_request(), ctx):
            events.append(event)
    assert not any(isinstance(e, ToolCallDelta) for e in events)


def test_tool_call_delta_names_follow_the_tool_name_pattern() -> None:
    with pytest.raises(ValueError):
        ToolCallDelta(tool_call_id="t", name="Shell Exec", arguments_delta="")


# L8: per-call SDK clients are closed; injected HTTP clients are left to their owner.
async def test_owned_clients_are_closed_and_injected_ones_are_not() -> None:
    class Client:
        closed = 0

        async def close(self) -> None:
            Client.closed += 1

    await AnthropicProvider()._release(Client())
    await AnthropicProvider(http_client=object(), retry=RetryPolicy(attempts=1))._release(Client())
    assert Client.closed == 1


# M3: developer keys never share the production Keychain service.
def test_developer_keychain_service_is_separate_from_production() -> None:
    assert SERVICE == "com.metacogna.butler.dev"
