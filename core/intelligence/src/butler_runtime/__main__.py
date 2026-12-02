"""Entrypoint: ``python -m butler_runtime --provider anthropic``. Spawned by Butler for Mac only."""

from __future__ import annotations

import argparse
import asyncio
import importlib
import os
import sys
import threading
from pathlib import Path

from butler_runtime import diagnostics
from butler_runtime.api.framing import FdFrameSink
from butler_runtime.api.server import RuntimeServer
from butler_runtime.providers.base import CapabilityRegistry, ModelProvider
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.runtime.model_router import ANTHROPIC_PROFILES, FAKE_PROFILES, ModelRouter, Profile, load_profiles


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(prog="butler-runtime", description=__doc__)
    parser.add_argument("--provider", choices=("anthropic", "fake"), required=True)
    parser.add_argument("--profiles", type=Path, help="JSON file of named model profiles")
    parser.add_argument("--fake-delay-ms", type=int, default=0, help="fake provider: delay between chunks")
    return parser.parse_args(argv)


def build_router(args: argparse.Namespace) -> ModelRouter:
    providers: dict[str, ModelProvider]
    profiles: dict[str, Profile]
    if args.provider == "fake":
        providers = {"fake": FakeProvider(chunk_delay_s=max(args.fake_delay_ms, 0) / 1000)}
        profiles = FAKE_PROFILES
    else:
        from butler_runtime.providers.anthropic import AnthropicProvider  # SDK itself stays lazy

        providers = {"anthropic": AnthropicProvider()}
        profiles = ANTHROPIC_PROFILES
        prewarm("anthropic")
    if args.profiles is not None:
        profiles = load_profiles(args.profiles)
    return ModelRouter(profiles, CapabilityRegistry(providers))


def prewarm(module: str) -> None:
    """Import a slow SDK off the event loop so the hello handshake is never delayed by it."""
    threading.Thread(target=importlib.import_module, args=(module,), name=f"prewarm-{module}", daemon=True).start()


def reserve_stdout_for_frames() -> int:
    """Move the real stdout to a private fd for frames and point fd 1 at stderr."""
    frames_fd = os.dup(sys.stdout.fileno())
    os.dup2(sys.stderr.fileno(), sys.stdout.fileno())
    sys.stdout = sys.stderr
    return frames_fd


async def run(router: ModelRouter, frames_fd: int) -> int:
    loop = asyncio.get_running_loop()
    reader = asyncio.StreamReader(limit=2 * 1024 * 1024)
    await loop.connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin.buffer)
    server = RuntimeServer(router, FdFrameSink(frames_fd))
    code = await server.serve(reader)
    diagnostics.log("exit", code=str(code), count=server.stats.frames_in)
    os.close(frames_fd)
    return code


def main(argv: list[str] | None = None) -> int:
    diagnostics.configure()
    args = parse_args(argv)
    router = build_router(args)
    frames_fd = reserve_stdout_for_frames()
    return asyncio.run(run(router, frames_fd))


if __name__ == "__main__":
    sys.exit(main())
