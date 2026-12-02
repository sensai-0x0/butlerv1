"""Length-prefixed frames: 4-byte little-endian uint32, then UTF-8 JSON (same as butler-bridge)."""

from __future__ import annotations

import asyncio
import json
import os
import struct
from typing import Any, Protocol

MAX_FRAME_BYTES = 1_048_576
_HEADER = struct.Struct("<I")


class FramingError(Exception):
    """The stream cannot be resynchronised; the channel must close."""


def encode_frame(obj: dict[str, Any]) -> bytes:
    body = json.dumps(obj, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    if not 0 < len(body) <= MAX_FRAME_BYTES:
        raise FramingError(f"frame body of {len(body)} bytes is out of range")
    return _HEADER.pack(len(body)) + body


async def read_frame(reader: asyncio.StreamReader) -> bytes | None:
    """Return one frame body, None on clean EOF, or raise FramingError."""
    try:
        header = await reader.readexactly(_HEADER.size)
    except asyncio.IncompleteReadError as exc:
        if not exc.partial:
            return None
        raise FramingError("truncated header") from exc
    (length,) = _HEADER.unpack(header)
    if not 0 < length <= MAX_FRAME_BYTES:
        raise FramingError(f"invalid frame length {length}")
    try:
        return await reader.readexactly(length)
    except asyncio.IncompleteReadError as exc:
        raise FramingError("truncated body") from exc


class FrameSink(Protocol):
    async def send(self, frame: dict[str, Any]) -> None: ...


class FdFrameSink:
    """Writes frames to a raw fd (the reserved stdout) off the event loop, one frame at a time."""

    def __init__(self, fd: int) -> None:
        self._fd = fd
        self._lock = asyncio.Lock()

    async def send(self, frame: dict[str, Any]) -> None:
        data = encode_frame(frame)
        # The write runs in its own task that holds the lock until the bytes are out; cancelling the
        # caller cannot release the lock mid-frame and let another frame interleave.
        await asyncio.shield(asyncio.ensure_future(self._locked_write(data)))

    async def _locked_write(self, data: bytes) -> None:
        async with self._lock:
            await asyncio.to_thread(_write_all, self._fd, data)


def _write_all(fd: int, data: bytes) -> None:
    view = memoryview(data)
    while view:
        written = os.write(fd, view)
        view = view[written:]
