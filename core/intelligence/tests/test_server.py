from __future__ import annotations

import asyncio
import json
import logging

import httpx2
import pytest

from butler_runtime.api.framing import encode_frame
from butler_runtime.api.messages import ModelRequest
from butler_runtime.providers.anthropic import AnthropicProvider
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.providers.retry import RetryPolicy
from butler_runtime.runtime.model_router import ANTHROPIC_PROFILES
from support import HELLO, generate_frame, make_server, send


async def handshake(server) -> None:
    await send(server, HELLO)


def code_of(frame: dict | None) -> str | None:
    return frame["error"]["code"] if frame and "error" in frame else None


async def test_hello_returns_version_and_capabilities() -> None:
    server, sink = make_server()
    await handshake(server)
    result = sink.terminal("hello-1")["result"]
    assert result["protocolVersion"] == 1
    assert result["capabilities"][0]["provider"] == "fake"
    from butler_runtime.runtime.behaviour import default_behaviour

    assert result["bundleVersion"] == default_behaviour().version  # Butler's only trusted promotion baseline


async def test_hello_with_no_common_version_is_unsupported() -> None:
    server, sink = make_server()
    await send(server, dict(HELLO, params=dict(HELLO["params"], supportedVersions=[7])))
    assert code_of(sink.terminal("hello-1")) == "unsupported_version"
    await send(server, {"protocolVersion": 1, "id": "p", "method": "runtime.ping", "params": {}})
    assert code_of(sink.terminal("p")) == "invalid_request"


async def test_requests_before_hello_are_rejected() -> None:
    server, sink = make_server()
    await send(server, generate_frame("g1", "hi"))
    assert code_of(sink.terminal("g1")) == "invalid_request"


async def test_ping_and_unknown_cancel() -> None:
    server, sink = make_server()
    await handshake(server)
    await send(server, {"protocolVersion": 1, "id": "p", "method": "runtime.ping", "params": {}})
    assert sink.terminal("p")["result"] == {"ok": True}
    await send(server, {"protocolVersion": 1, "id": "c", "method": "runtime.cancel", "params": {"targetId": "x"}})
    assert sink.terminal("c")["result"] == {"cancelled": False}


async def test_stream_emits_events_then_one_result() -> None:
    server, sink = make_server()
    await handshake(server)
    await send(server, generate_frame("s1", "one two"))
    await sink.wait_for(lambda f: f.get("inReplyTo") == "s1" and "result" in f)
    replies = sink.replies_to("s1")
    events = [f["event"] for f in replies if "event" in f]
    assert "".join(e["text"] for e in events if e["type"] == "text_delta") == "You said: one two"
    assert next(f for f in replies if "result" in f)["result"]["response"]["content"] == "You said: one two"
    assert all(e["type"] != "done" for e in events)
    assert "result" in replies[-1]


async def test_generate_returns_result() -> None:
    server, sink = make_server()
    await handshake(server)
    await send(server, generate_frame("g1", "hey", method="runtime.generate"))
    frame = await sink.wait_for(lambda f: f.get("inReplyTo") == "g1")
    assert frame["result"]["response"]["finishReason"] == "stop"


async def test_provider_fault_becomes_typed_error() -> None:
    server, sink = make_server()
    await handshake(server)
    await send(server, generate_frame("g1", "#fault:provider_rate_limited"))
    frame = await sink.wait_for(lambda f: f.get("inReplyTo") == "g1")
    assert frame["error"] == {"code": "provider_rate_limited", "message": frame["error"]["message"],
                              "retryable": True}


async def test_cancel_mid_stream_ends_with_cancelled_error() -> None:
    server, sink = make_server(FakeProvider(slow_delay_s=0.05))
    await handshake(server)
    await send(server, generate_frame("s1", "#slow a b c d e f g h i j k l"))
    await sink.wait_for(lambda f: f.get("inReplyTo") == "s1" and "event" in f)
    await send(server, {"protocolVersion": 1, "id": "c1", "method": "runtime.cancel", "params": {"targetId": "s1"}})
    assert sink.terminal("c1")["result"] == {"cancelled": True}
    frame = await sink.wait_for(lambda f: f.get("inReplyTo") == "s1" and "error" in f)
    assert frame["error"]["code"] == "cancelled"
    assert not any("result" in f for f in sink.replies_to("s1"))


async def test_deadline_expiry_is_timeout() -> None:
    server, sink = make_server(FakeProvider(slow_delay_s=0.2))
    await handshake(server)
    await send(server, generate_frame("s1", "#slow a b c", deadlineMs=50))
    frame = await sink.wait_for(lambda f: f.get("inReplyTo") == "s1" and ("error" in f or "result" in f))
    assert code_of(frame) == "timeout"


async def test_duplicate_in_flight_id_is_rejected() -> None:
    server, sink = make_server(FakeProvider(slow_delay_s=0.05))
    await handshake(server)
    await send(server, generate_frame("s1", "#slow a b c"))
    await send(server, generate_frame("s1", "again"))
    frame = await sink.wait_for(lambda f: f.get("inReplyTo") == "s1" and code_of(f) == "invalid_request")
    assert frame


async def test_host_methods_are_not_served_by_runtime() -> None:
    server, sink = make_server()
    await handshake(server)
    await send(server, {"protocolVersion": 1, "id": "k", "method": "host.credentials.get",
                        "params": {"provider": "anthropic"}})
    assert code_of(sink.terminal("k")) == "invalid_request"


async def test_shutdown_cancels_in_flight_then_acknowledges() -> None:
    server, sink = make_server(FakeProvider(slow_delay_s=0.1))
    await handshake(server)
    await send(server, generate_frame("s1", "#slow a b c d"))
    await send(server, {"protocolVersion": 1, "id": "q", "method": "runtime.shutdown", "params": {}})
    assert sink.terminal("q")["result"] == {"ok": True}
    assert code_of(sink.terminal("s1")) == "cancelled"
    ids = [f.get("inReplyTo") for f in sink.frames]
    assert ids.index("s1") < ids.index("q")


@pytest.mark.parametrize("body", [b"\xff\xfe", b"not json", b"[1,2]", b'{"protocolVersion":1}', b"{}"])
async def test_malformed_frames_get_error_without_crashing(body: bytes) -> None:
    server, sink = make_server()
    await server.handle_frame(body)
    assert sink.frames and "error" in sink.frames[-1]
    assert "inReplyTo" not in sink.frames[-1]


async def test_invalid_request_with_recoverable_id_is_correlated() -> None:
    server, sink = make_server()
    await send(server, {"protocolVersion": 1, "id": "bad", "method": "runtime.generate", "params": {}})
    assert code_of(sink.terminal("bad")) == "invalid_request"


async def test_unsolicited_replies_and_events_are_dropped() -> None:
    server, sink = make_server()
    await send(server, {"protocolVersion": 1, "id": "r", "inReplyTo": "nobody", "result": {}})
    await send(server, {"protocolVersion": 1, "id": "e", "inReplyTo": "x", "event": {"type": "text_delta",
                                                                                      "text": "x"}})
    assert server.stats.dropped == 2 and sink.frames == []


async def test_serve_loop_reads_frames_until_eof_and_stops_on_framing_error() -> None:
    server, sink = make_server()
    reader = asyncio.StreamReader()
    reader.feed_data(encode_frame(HELLO))
    reader.feed_eof()
    assert await server.serve(reader) == 0
    assert sink.terminal("hello-1")
    server2, _ = make_server()
    bad = asyncio.StreamReader()
    bad.feed_data((2_000_000).to_bytes(4, "little"))
    bad.feed_eof()
    assert await server2.serve(bad) == 2


# --- credentials through the host -----------------------------------------------------------

PLACEHOLDER_CREDENTIAL = "placeholder-credential-for-tests-0123456789"


async def test_credentials_fetched_from_host_and_never_logged(caplog) -> None:
    def responder(request: httpx2.Request) -> httpx2.Response:
        assert request.headers["authorization"].endswith(PLACEHOLDER_CREDENTIAL)
        return httpx2.Response(401, json={"type": "error", "error": {"type": "authentication_error",
                                                                     "message": "bad key"}})

    provider = AnthropicProvider(http_client=httpx2.AsyncClient(transport=httpx2.MockTransport(responder)),
                                 retry=RetryPolicy(attempts=1))
    server, sink = make_server(provider, ANTHROPIC_PROFILES)
    caplog.set_level(logging.DEBUG)
    await handshake(server)
    await send(server, generate_frame("g1", "hello", method="runtime.generate"))
    ask = await sink.wait_for(lambda f: f.get("method") == "host.credentials.get")
    assert ask["params"] == {"provider": "anthropic"}
    await send(server, {"protocolVersion": 1, "id": "h1", "inReplyTo": ask["id"],
                        "result": {"provider": "anthropic", "secret": PLACEHOLDER_CREDENTIAL}})
    frame = await sink.wait_for(lambda f: f.get("inReplyTo") == "g1")
    assert code_of(frame) == "provider_auth"
    assert PLACEHOLDER_CREDENTIAL not in caplog.text
    assert PLACEHOLDER_CREDENTIAL not in json.dumps([f for f in sink.frames if f.get("inReplyTo") != ask["id"]])
    assert server.host.pending_count == 0


async def test_host_denial_and_wrong_provider_and_bad_result() -> None:
    provider = AnthropicProvider(retry=RetryPolicy(attempts=1))
    for reply, expected in [
        ({"error": {"code": "policy_denied", "message": "Cloud inference is off.", "retryable": False}},
         "policy_denied"),
        ({"result": {"provider": "openai", "secret": "x"}}, "policy_denied"),
        ({"result": {"provider": "anthropic"}}, "invalid_request"),
    ]:
        server, sink = make_server(provider, ANTHROPIC_PROFILES)
        await handshake(server)
        await send(server, generate_frame("g1", "hello", method="runtime.generate"))
        ask = await sink.wait_for(lambda f: f.get("method") == "host.credentials.get")
        await send(server, {"protocolVersion": 1, "id": "h1", "inReplyTo": ask["id"], **reply})
        frame = await sink.wait_for(lambda f: f.get("inReplyTo") == "g1")
        assert code_of(frame) == expected


async def test_host_timeout_is_typed() -> None:
    server, sink = make_server(AnthropicProvider(retry=RetryPolicy(attempts=1)), ANTHROPIC_PROFILES)
    server.host._timeout_s = 0.05
    await handshake(server)
    await send(server, generate_frame("g1", "hello", method="runtime.generate"))
    frame = await sink.wait_for(lambda f: f.get("inReplyTo") == "g1")
    assert code_of(frame) == "timeout"


async def test_stream_without_done_is_internal_error() -> None:
    class Broken(FakeProvider):
        async def stream(self, request: ModelRequest, ctx):
            if False:
                yield None

    server, sink = make_server(Broken())
    await handshake(server)
    await send(server, generate_frame("s1", "x"))
    frame = await sink.wait_for(lambda f: f.get("inReplyTo") == "s1")
    assert code_of(frame) == "internal"


async def test_unexpected_exception_is_internal_and_loop_survives() -> None:
    class Exploding(FakeProvider):
        async def generate(self, request, ctx):
            raise ZeroDivisionError

    server, sink = make_server(Exploding())
    await handshake(server)
    await send(server, generate_frame("g1", "x", method="runtime.generate"))
    assert code_of(await sink.wait_for(lambda f: f.get("inReplyTo") == "g1")) == "internal"
    await send(server, {"protocolVersion": 1, "id": "p", "method": "runtime.ping", "params": {}})
    assert sink.terminal("p")["result"] == {"ok": True}
