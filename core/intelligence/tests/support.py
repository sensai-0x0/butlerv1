"""In-memory harness for driving RuntimeServer frame by frame."""

from __future__ import annotations

import asyncio
import json
from typing import Any

from butler_runtime.api.framing import encode_frame
from butler_runtime.api.server import RuntimeServer
from butler_runtime.providers.base import CapabilityRegistry, ModelProvider
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.runtime.model_router import DEFAULT_TIERS, FAKE_PROFILES, FAKE_TIERS, AnyProfile, ModelRouter

HELLO = {"protocolVersion": 1, "id": "hello-1", "method": "runtime.hello",
         "params": {"supportedVersions": [1], "host": {"app": "butler-macos", "version": "test"}}}


class MemorySink:
    def __init__(self) -> None:
        self.frames: list[dict[str, Any]] = []
        self.changed = asyncio.Event()

    async def send(self, frame: dict[str, Any]) -> None:
        encode_frame(frame)  # enforce the same size rule as the real sink
        self.frames.append(frame)
        self.changed.set()

    def replies_to(self, request_id: str) -> list[dict[str, Any]]:
        return [f for f in self.frames if f.get("inReplyTo") == request_id]

    def terminal(self, request_id: str) -> dict[str, Any] | None:
        for frame in self.replies_to(request_id):
            if "result" in frame or "error" in frame:
                return frame
        return None

    async def wait_for(self, predicate, timeout: float = 2.0) -> dict[str, Any]:
        async with asyncio.timeout(timeout):
            while True:
                for frame in self.frames:
                    if predicate(frame):
                        return frame
                self.changed.clear()
                await self.changed.wait()


def make_server(provider: ModelProvider | None = None, profiles: dict[str, AnyProfile] | None = None
                ) -> tuple[RuntimeServer, MemorySink]:
    provider = provider or FakeProvider()
    sink = MemorySink()
    tiers = FAKE_TIERS if provider.name == "fake" else DEFAULT_TIERS
    router = ModelRouter(profiles or FAKE_PROFILES, CapabilityRegistry({provider.name: provider}), tiers=tiers)
    return RuntimeServer(router, sink), sink


async def send(server: RuntimeServer, frame: dict[str, Any]) -> None:
    await server.handle_frame(json.dumps(frame).encode())


def generate_frame(frame_id: str, text: str, method: str = "runtime.stream", **extra) -> dict[str, Any]:
    return {"protocolVersion": 1, "id": frame_id, "method": method, **extra, "params": {"request": {
        "requestId": f"r-{frame_id}", "modelProfile": "chat.default",
        "messages": [{"role": "user", "content": [{"type": "text", "text": text}]}]}}}
