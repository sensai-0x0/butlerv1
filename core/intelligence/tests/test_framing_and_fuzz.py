"""Frame codec and malformed-input fuzzing: the loop fails closed and never crashes (P2.3.2)."""

from __future__ import annotations

import asyncio
import json
import os
import random

import pytest

from butler_runtime.api.framing import MAX_FRAME_BYTES, FdFrameSink, FramingError, encode_frame, read_frame
from butler_runtime.diagnostics import shape
from support import HELLO, make_server


def reader_with(data: bytes) -> asyncio.StreamReader:
    reader = asyncio.StreamReader()
    reader.feed_data(data)
    reader.feed_eof()
    return reader


async def test_round_trip_little_endian() -> None:
    frame = encode_frame({"a": "é"})
    assert frame[:4] == len(frame[4:]).to_bytes(4, "little")
    assert json.loads(await read_frame(reader_with(frame))) == {"a": "é"}


async def test_clean_eof_returns_none() -> None:
    assert await read_frame(reader_with(b"")) is None


@pytest.mark.parametrize("data", [b"\x01\x00", (0).to_bytes(4, "little"),
                                  (MAX_FRAME_BYTES + 1).to_bytes(4, "little"),
                                  (10).to_bytes(4, "little") + b"short"])
async def test_bad_frames_raise(data: bytes) -> None:
    with pytest.raises(FramingError):
        await read_frame(reader_with(data))


def test_oversize_frame_cannot_be_encoded() -> None:
    with pytest.raises(FramingError):
        encode_frame({"x": "a" * MAX_FRAME_BYTES})


async def test_fd_sink_serialises_concurrent_writes() -> None:
    read_fd, write_fd = os.pipe()
    sink = FdFrameSink(write_fd)
    await asyncio.gather(*(sink.send({"n": i, "pad": "x" * 2000}) for i in range(20)))
    os.close(write_fd)
    with os.fdopen(read_fd, "rb") as pipe:
        reader = reader_with(pipe.read())
    seen = [json.loads(await read_frame(reader))["n"] for _ in range(20)]
    assert sorted(seen) == list(range(20))


async def test_fuzzed_frame_bodies_never_crash_the_server() -> None:
    rng = random.Random(1234)
    server, sink = make_server()
    await server.handle_frame(json.dumps(HELLO).encode())
    mutations = [
        lambda: bytes(rng.getrandbits(8) for _ in range(rng.randint(1, 64))),
        lambda: json.dumps({"protocolVersion": rng.choice([0, 1, "1", None, True]),
                            "id": rng.choice(["", "x", 5, None]),
                            rng.choice(["method", "result", "error", "event"]): rng.choice([{}, [], "x", 1])}).encode(),
        lambda: json.dumps({"protocolVersion": 1, "id": "f", "method": "runtime.stream",
                            "params": {"request": {"requestId": "r", "modelProfile": rng.choice(["chat.default", "x"]),
                                                   "messages": rng.choice([[], [{}], "x"])}}}).encode(),
        lambda: json.dumps(rng.choice([None, 1, "s", [], {"protocolVersion": 1}])).encode(),
    ]
    for _ in range(300):
        await server.handle_frame(rng.choice(mutations)())
    await server.handle_frame(json.dumps({"protocolVersion": 1, "id": "alive", "method": "runtime.ping",
                                          "params": {}}).encode())
    assert sink.terminal("alive")["result"] == {"ok": True}
    assert server.stats.errors_sent >= 300


def test_diagnostics_shape_drops_unknown_and_long_fields() -> None:
    line = json.loads(shape("x", method="runtime.ping", prompt="secret text", model="m" * 100, count=3))
    assert line == {"event": "x", "method": "runtime.ping", "count": 3}
