"""P7.4 resilience: a rate-limit storm across concurrent calls stays bounded, typed, and recoverable."""

from __future__ import annotations

import asyncio

import httpx2

from butler_runtime.api.host_client import HostClient
from butler_runtime.api.server import MAX_IN_FLIGHT, RuntimeServer
from butler_runtime.providers.anthropic import AnthropicProvider
from butler_runtime.providers.base import CapabilityRegistry
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.providers.retry import RetryPolicy
from butler_runtime.runtime.model_router import DEFAULT_PROFILES, DEFAULT_TIERS, ModelRouter
from support import HELLO, MemorySink, generate_frame, make_server, send
from test_anthropic_provider import Recorder, error_body


class InstantKeyHost(HostClient):
    """Host stub: answers credential requests immediately (the storm is about the provider)."""

    async def credentials(self, provider: str) -> str:
        return "placeholder-credential"


async def test_rate_limit_storm_is_bounded_typed_and_recoverable() -> None:
    attempts_per_call, calls = 3, 12
    recorder = Recorder(lambda r, n: httpx2.Response(429, json=error_body("rate_limit_error"),
                                                     headers={"retry-after": "0"}))

    async def no_sleep(_: float) -> None:
        await asyncio.sleep(0)

    provider = AnthropicProvider(http_client=httpx2.AsyncClient(transport=httpx2.MockTransport(recorder)),
                                 retry=RetryPolicy(attempts=attempts_per_call), sleep=no_sleep)
    frames = MemorySink()
    router = ModelRouter(DEFAULT_PROFILES, CapabilityRegistry({"anthropic": provider}), tiers=DEFAULT_TIERS)
    server = RuntimeServer(router, frames, host=InstantKeyHost(frames))
    await send(server, HELLO)
    for i in range(calls):
        await send(server, generate_frame(f"g{i}", "hello", method="runtime.generate"))
    for i in range(calls):
        frame = await frames.wait_for(lambda f, i=i: f.get("inReplyTo") == f"g{i}" and "error" in f, timeout=10)
        assert frame["error"]["code"] == "provider_rate_limited" and frame["error"]["retryable"]
    assert len(recorder.requests) == calls * attempts_per_call  # bounded: never more than the retry budget
    await send(server, {"protocolVersion": 1, "id": "alive", "method": "runtime.ping", "params": {}})
    assert (await frames.wait_for(lambda f: f.get("inReplyTo") == "alive"))["result"] == {"ok": True}


async def test_in_flight_cap_sheds_load_with_a_typed_error() -> None:
    server, frames = make_server(FakeProvider(slow_delay_s=0.2))
    await send(server, HELLO)
    for i in range(MAX_IN_FLIGHT + 3):
        await send(server, generate_frame(f"s{i}", "#slow a b c"))
    shed = await frames.wait_for(lambda f: "error" in f and f["error"]["code"] == "provider_rate_limited")
    assert shed["error"]["retryable"]
    await send(server, {"protocolVersion": 1, "id": "q", "method": "runtime.shutdown", "params": {}})
    await frames.wait_for(lambda f: f.get("inReplyTo") == "q", timeout=10)
