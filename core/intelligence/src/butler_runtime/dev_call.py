"""Developer-only harness: one real model call outside Butler for Mac.

Keys come from the login Keychain (developer service com.metacogna.butler.dev), never from files
or argv.
Store them once in your own terminal; `-w` with no value prompts without echoing, and `-T ""`
makes every read ask you first:

    security add-generic-password -U -T "" -s com.metacogna.butler.dev -a butler.provider.anthropic.key -w
    security add-generic-password -U -T "" -s com.metacogna.butler.dev -a butler.dev.langsmith.key -w

Then:

    uv run python -m butler_runtime.dev_call "Say hello"
    LANGSMITH_PROJECT=butler-runtime-dev \
        [BUTLER_RUNTIME_LANGSMITH_WORKSPACE_ID=<uuid>] [BUTLER_RUNTIME_LANGSMITH_ENDPOINT=https://...] \
        uv run --extra tracing python -m butler_runtime.dev_call "Say hello"
"""

from __future__ import annotations

import asyncio
import os
import sys

from butler_runtime.api.errors import RuntimeFault
from butler_runtime.api.events import DoneEvent, TextDelta
from butler_runtime.api.messages import ModelRequest
from butler_runtime.dev_keychain import KeychainLookupError, keychain_credentials, keychain_secret
from butler_runtime.observability.tracing import LangSmithSettings, TraceSink
from butler_runtime.providers.anthropic import AnthropicProvider
from butler_runtime.providers.base import CapabilityRegistry, CredentialSupplier, ModelProvider
from butler_runtime.providers.gemini import GeminiProvider
from butler_runtime.providers.traced import TracedProvider
from butler_runtime.runtime.intelligence import CredentialsOnlyHost, IntelligenceService
from butler_runtime.runtime.model_router import DEFAULT_PROFILES, DEFAULT_TIERS, ModelRouter, prefer_fast_provider

TRACE_PROJECT_ENV = "BUTLER_RUNTIME_LANGSMITH_PROJECT"
# Names shared with Butler for Mac's development dotenv (ADR-0029). The BUTLER_RUNTIME_ prefix wins
# so an explicit dev_call override beats a project inherited from a shared developer shell.
LANGSMITH_ENV_ALIASES: dict[str, tuple[str, ...]] = {
    "project": (TRACE_PROJECT_ENV, "LANGSMITH_PROJECT"),
    "endpoint": ("BUTLER_RUNTIME_LANGSMITH_ENDPOINT", "LANGSMITH_ENDPOINT"),
    "workspace_id": ("BUTLER_RUNTIME_LANGSMITH_WORKSPACE_ID", "LANGSMITH_WORKSPACE_ID"),
}
PROVIDERS_ENV = "BUTLER_RUNTIME_PROVIDERS"  # e.g. "anthropic,gemini"
FAST_PROVIDER_ENV = "BUTLER_RUNTIME_FAST_PROVIDER"  # anthropic (Haiku) or gemini (Flash)
PROFILE_ENV = "BUTLER_RUNTIME_PROFILE"  # e.g. summarize.fast, reason.deep


def tracing_sink_from_env(environ: dict[str, str], credentials: CredentialSupplier = keychain_credentials
                          ) -> TraceSink | None:
    project = _first_set(environ, "project")
    if not project:
        return None
    settings = LangSmithSettings.create(
        project,
        endpoint=_first_set(environ, "endpoint"),
        workspace_id=_first_set(environ, "workspace_id"),
    )
    from butler_runtime.observability.langsmith_sink import LangSmithSink

    sink = LangSmithSink(settings)
    sink.attach_credentials(credentials)
    return sink


def _first_set(environ: dict[str, str], setting: str) -> str | None:
    return next((environ[name] for name in LANGSMITH_ENV_ALIASES[setting] if environ.get(name)), None)


async def call(prompt: str, sink: TraceSink | None = None,
               credentials: CredentialSupplier = keychain_credentials) -> int:
    providers: dict[str, ModelProvider] = {"anthropic": AnthropicProvider(), "gemini": GeminiProvider()}
    if sink is not None:
        providers = {name: TracedProvider(p, sink) for name, p in providers.items()}
    enabled = frozenset(p.strip() for p in os.environ.get(PROVIDERS_ENV, "anthropic").split(",") if p.strip())
    tiers = prefer_fast_provider(DEFAULT_TIERS, os.environ.get(FAST_PROVIDER_ENV, "anthropic"))
    router = ModelRouter(DEFAULT_PROFILES, CapabilityRegistry(providers), tiers=tiers, enabled=enabled)
    service = IntelligenceService(router)
    request = ModelRequest.model_validate({
        "requestId": "dev-call",
        "modelProfile": os.environ.get(PROFILE_ENV, "chat.default"),
        "messages": [{"role": "user", "content": [{"type": "text", "text": prompt}]}],
    })
    prepared = await service.prepare(request, CredentialsOnlyHost(credentials))
    route, request = prepared.route, prepared.request
    print(f"[route] {route.context.tier or 'fixed'} → {route.provider.name}:{route.context.model} "
          f"({', '.join(route.context.route_reasons) or 'profile'})", file=sys.stderr)
    try:
        async for event in route.provider.stream(request, route.context):
            if isinstance(event, TextDelta):
                print(event.text, end="", flush=True)
            elif isinstance(event, DoneEvent):
                usage = event.response.usage
                print(f"\n[{event.response.model} · {event.response.finish_reason} · "
                      f"in {usage.input_tokens} / out {usage.output_tokens} tokens]")
    except RuntimeFault as fault:
        print(f"\n[error] {fault.code.value}: {fault.message}", file=sys.stderr)
        return 1
    finally:
        if sink is not None:
            await asyncio.to_thread(sink.flush)
            print("[tracing] flushed to LangSmith (if the key was found)", file=sys.stderr)
    return 0


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    if not args:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        for provider in os.environ.get(PROVIDERS_ENV, "anthropic").split(","):
            if provider.strip():
                keychain_secret(provider.strip())  # pre-flight so a missing key prints how to store it
    except KeychainLookupError as exc:
        print(f"[keychain] {exc}", file=sys.stderr)
        return 2
    try:
        sink = tracing_sink_from_env(dict(os.environ))
    except ValueError as exc:
        print(f"[tracing] {exc}", file=sys.stderr)
        return 2
    return asyncio.run(call(" ".join(args), sink))


if __name__ == "__main__":
    sys.exit(main())
