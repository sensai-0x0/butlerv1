"""Entrypoint: ``python -m butler_runtime --provider anthropic``. Spawned by Butler for Mac only."""

from __future__ import annotations

import argparse
import asyncio
import importlib
import os
import sys
import threading
from pathlib import Path
from typing import TYPE_CHECKING

from butler_runtime import diagnostics
from butler_runtime.api.framing import FdFrameSink
from butler_runtime.api.server import RuntimeServer
from butler_runtime.hardening import harden_process
from butler_runtime.observability.tracing import LangSmithSettings, TraceSink
from butler_runtime.providers.base import CapabilityRegistry, ModelProvider
from butler_runtime.providers.fake import FakeProvider
from butler_runtime.providers.traced import TracedProvider
from butler_runtime.runtime.behaviour import load as load_behaviour
from butler_runtime.runtime.behaviour import merge_profiles
from butler_runtime.runtime.complexity import Tier
from butler_runtime.runtime.model_router import (
    DEFAULT_PROFILES,
    DEFAULT_TIERS,
    FAKE_TIERS,
    AnyProfile,
    ModelChoice,
    ModelRouter,
    load_profiles,
    prefer_fast_provider,
)

if TYPE_CHECKING:
    from butler_runtime.observability.langsmith_sink import LangSmithSink


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(prog="butler-runtime", description=__doc__)
    parser.add_argument("--provider", choices=("cloud", "anthropic", "fake"), required=True,
                        help="cloud: real providers (anthropic is an alias); fake: deterministic test provider")
    parser.add_argument("--providers", default="anthropic",
                        help="comma list of cloud providers with a saved key: anthropic, gemini")
    parser.add_argument("--fast-provider", choices=("anthropic", "gemini"), default="anthropic",
                        help="which provider serves the fast tier first (Haiku or Gemini Flash)")
    parser.add_argument("--profiles", type=Path, help="JSON file of named model profiles")
    parser.add_argument("--bundle", type=Path,
                        help="canonical behaviour bundle approved in Butler.app (ADR-0022); excludes --profiles")
    parser.add_argument("--fake-delay-ms", type=int, default=0, help="fake provider: delay between chunks")
    parser.add_argument("--log-level", choices=tuple(diagnostics.LEVELS), default="info",
                        help="stderr diagnostics threshold (config/*.yaml logging.runtime)")
    tracing = parser.add_argument_group("LangSmith tracing (developer builds only, off by default; ADR-0018)")
    tracing.add_argument("--langsmith-project", help="enable tracing into this LangSmith project")
    tracing.add_argument("--langsmith-endpoint", help="LangSmith API URL (https)")
    tracing.add_argument("--langsmith-workspace-id", help="LangSmith workspace UUID")
    tracing.add_argument("--langsmith-include-content", action="store_true",
                         help="also send prompts and completions (default: shape and usage only)")
    return parser.parse_args(argv)


def build_tracing(args: argparse.Namespace, session: object | None = None) -> LangSmithSink | None:
    """LangSmith sink when configured, else None. Misconfiguration fails start-up loudly.

    The key is not configured here: the sink asks Butler for Mac for it (Keychain) on first use.
    """
    if args.langsmith_project is None:
        return None
    settings = LangSmithSettings.create(
        args.langsmith_project,
        endpoint=args.langsmith_endpoint,
        workspace_id=args.langsmith_workspace_id,
        include_content=args.langsmith_include_content,
    )
    from butler_runtime.observability.langsmith_sink import LangSmithSink  # optional extra, imported lazily

    diagnostics.log("tracing_enabled", provider="langsmith", reason="content" if settings.include_content else "shape")
    return LangSmithSink(settings, session=session)


CLOUD_PROVIDERS = ("anthropic", "gemini")


def _cloud_providers(names: list[str]) -> dict[str, ModelProvider]:
    providers: dict[str, ModelProvider] = {}
    if "anthropic" in names:
        from butler_runtime.providers.anthropic import AnthropicProvider  # SDK itself stays lazy

        providers["anthropic"] = AnthropicProvider()
        prewarm("anthropic")
    if "gemini" in names:
        from butler_runtime.providers.gemini import GeminiProvider

        providers["gemini"] = GeminiProvider()
        prewarm("google.genai")
    return providers


def build_router(args: argparse.Namespace, sink: TraceSink | None = None) -> ModelRouter:
    providers: dict[str, ModelProvider]
    profiles: dict[str, AnyProfile] = dict(DEFAULT_PROFILES)
    tiers: dict[Tier, tuple[ModelChoice, ...]]
    if args.provider == "fake":
        providers = {"fake": FakeProvider(chunk_delay_s=max(args.fake_delay_ms, 0) / 1000)}
        tiers = dict(FAKE_TIERS)
    else:
        names = [n.strip() for n in args.providers.split(",") if n.strip()]
        unknown = sorted(set(names) - set(CLOUD_PROVIDERS))
        if unknown or not names:
            raise ValueError(f"unknown or empty --providers: {unknown or names}")
        providers = _cloud_providers(names)
        tiers = prefer_fast_provider(DEFAULT_TIERS, args.fast_provider)
    behaviour = None
    if args.bundle is not None:
        if args.profiles is not None:
            raise ValueError("--bundle and --profiles cannot be combined")
        behaviour = load_behaviour(args.bundle)
        profiles = merge_profiles(profiles, behaviour.profiles)  # later profiles and preferences keep defaults
        if args.provider != "fake":  # the fake provider keeps its own tiers, so experiments stay offline
            tiers = prefer_fast_provider(behaviour.tiers, args.fast_provider)
    if args.profiles is not None:
        loaded_profiles, loaded_tiers = load_profiles(args.profiles)
        profiles = loaded_profiles
        tiers = loaded_tiers or tiers
    if sink is not None:
        providers = {name: TracedProvider(provider, sink) for name, provider in providers.items()}
    return ModelRouter(profiles, CapabilityRegistry(providers), tiers=tiers, behaviour=behaviour)


def prewarm(module: str) -> None:
    """Import a slow SDK off the event loop so the hello handshake is never delayed by it."""
    threading.Thread(target=importlib.import_module, args=(module,), name=f"prewarm-{module}", daemon=True).start()


def reserve_stdout_for_frames() -> int:
    """Move the real stdout to a private fd for frames and point fd 1 at stderr."""
    frames_fd = os.dup(sys.stdout.fileno())
    os.dup2(sys.stderr.fileno(), sys.stdout.fileno())
    sys.stdout = sys.stderr
    return frames_fd


async def run(router: ModelRouter, frames_fd: int, sink: LangSmithSink | None = None) -> int:
    loop = asyncio.get_running_loop()
    reader = asyncio.StreamReader(limit=2 * 1024 * 1024)
    await loop.connect_read_pipe(lambda: asyncio.StreamReaderProtocol(reader), sys.stdin.buffer)
    server = RuntimeServer(router, FdFrameSink(frames_fd))
    if sink is not None:
        sink.attach_credentials(server.host.credentials)  # tracing key comes from the host's Keychain
    code = await server.serve(reader)
    if sink is not None:
        await asyncio.to_thread(sink.flush)  # deliver queued traces before exiting
    diagnostics.log("exit", code=str(code), count=server.stats.frames_in)
    os.close(frames_fd)
    return code


def main(argv: list[str] | None = None) -> int:
    diagnostics.configure()
    args = parse_args(argv)
    diagnostics.configure(diagnostics.level_from_name(args.log_level))
    try:
        sink = build_tracing(args)  # validate configuration before touching the process
    except (ValueError, ImportError) as exc:  # ImportError: the `tracing` extra is not installed
        diagnostics.log("tracing_config_error", error_class=type(exc).__name__)
        return 2
    report = harden_process()  # before any thread starts or the frame channel opens
    diagnostics.log("hardened", count=report.closed_fds)
    try:
        router = build_router(args, sink)
    except ValueError as exc:
        diagnostics.log("router_config_error", error_class=type(exc).__name__)
        return 2
    frames_fd = reserve_stdout_for_frames()
    return asyncio.run(run(router, frames_fd, sink))


if __name__ == "__main__":
    sys.exit(main())
