"""Length-prefixed frames on stdio: 4-byte little-endian length, then UTF-8 JSON (same framing as the runtime)."""

from __future__ import annotations

import struct
from typing import BinaryIO

MAX_FRAME_BYTES = 4 * 1024 * 1024  # an ingest batch of 100 events fits comfortably
_HEADER = struct.Struct("<I")


class FrameError(Exception):
    """Fatal: the stream is out of sync or the peer sent something that is not a frame."""


def read_frame(stream: BinaryIO) -> bytes | None:
    """Next frame body, or None at a clean end of stream."""
    header = stream.read(_HEADER.size)
    if not header:
        return None
    if len(header) < _HEADER.size:
        raise FrameError("truncated frame header")
    (length,) = _HEADER.unpack(header)
    if length == 0 or length > MAX_FRAME_BYTES:
        raise FrameError(f"frame length {length} out of bounds")
    body = stream.read(length)
    if len(body) < length:
        raise FrameError("truncated frame body")
    return body


def write_frame(stream: BinaryIO, body: bytes) -> None:
    if not body or len(body) > MAX_FRAME_BYTES:
        raise FrameError("frame body out of bounds")
    stream.write(_HEADER.pack(len(body)) + body)
    stream.flush()
