"""Developer-only harness: one real model call outside Butler for Mac.

    BUTLER_RUNTIME_DEV_KEY_FILE=~/.config/butler/anthropic.key \
        uv run python -m butler_runtime.dev_call "Say hello"

The key is read from a file that must be mode 0600 and owned by you. It is never taken from argv.

Optional LangSmith tracing of the call (shape and usage only):

    BUTLER_RUNTIME_LANGSMITH_PROJECT=butler-runtime-dev \
    BUTLER_RUNTIME_LANGSMITH_KEY_FILE=~/.config/butler/langsmith.key \
    [BUTLER_RUNTIME_LANGSMITH_WORKSPACE_ID=<uuid>] [BUTLER_RUNTIME_LANGSMITH_ENDPOINT=https://...] \
        uv run --extra tracing python -m butler_runtime.dev_call "Say hello"
"""

from __future__ import annotations

import asyncio
import os
import sys
from pathlib import Path

from butler_runtime.api.errors import RuntimeFault
from butler_runtime.api.events import DoneEvent, TextDelta
from butler_runtime.api.messages import ModelRequest
from butler_runtime.observability.tracing import LangSmithSettings, TraceSink
from butler_runtime.providers.anthropic import AnthropicProvider
from butler_runtime.providers.base import CapabilityRegistry, ModelProvider
from butler_runtime.providers.traced import TracedProvider
from butler_runtime.runtime.model_router import ANTHROPIC_PROFILES, ModelRouter
from butler_runtime.secret_files import read_secret_file as read_key_file

KEY_FILE_ENV = "BUTLER_RUNTIME_DEV_KEY_FILE"
TRACE_PROJECT_ENV = "BUTLER_RUNTIME_LANGSMITH_PROJECT"
TRACE_KEY_FILE_ENV = "BUTLER_RUNTIME_LANGSMITH_KEY_FILE"


def tracing_sink_from_env(environ: dict[str, str]) -> TraceSink | None:
    project, key_file = environ.get(TRACE_PROJECT_ENV), environ.get(TRACE_KEY_FILE_ENV)
    if not project and not key_file:
        return None
    if not project or not key_file:
        raise ValueError(f"set both {TRACE_PROJECT_ENV} and {TRACE_KEY_FILE_ENV}")
    settings = LangSmithSettings.from_key_file(
        project,
        Path(key_file),
        endpoint=environ.get("BUTLER_RUNTIME_LANGSMITH_ENDPOINT"),
        workspace_id=environ.get("BUTLER_RUNTIME_LANGSMITH_WORKSPACE_ID"),
    )
    from butler_runtime.observability.langsmith_sink import LangSmithSink

    return LangSmithSink.from_settings(settings)


async def call(prompt: str, key_path: Path, sink: TraceSink | None = None) -> int:
    async def credentials(_: str) -> str:
        return read_key_file(key_path)

    provider: ModelProvider = AnthropicProvider()
    if sink is not None:
        provider = TracedProvider(provider, sink)
    router = ModelRouter(ANTHROPIC_PROFILES, CapabilityRegistry({"anthropic": provider}))
    route = router.resolve("chat.default", credentials, None)
    request = ModelRequest.model_validate({
        "requestId": "dev-call",
        "modelProfile": "chat.default",
        "messages": [{"role": "user", "content": [{"type": "text", "text": prompt}]}],
    })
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
            print("[trace sent to LangSmith]", file=sys.stderr)
    return 0


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    key_file = os.environ.get(KEY_FILE_ENV)
    if not args or not key_file:
        print(__doc__, file=sys.stderr)
        return 2
    try:
        sink = tracing_sink_from_env(dict(os.environ))
    except (OSError, ValueError) as exc:
        print(f"[tracing] {exc}", file=sys.stderr)
        return 2
    return asyncio.run(call(" ".join(args), Path(key_file).expanduser(), sink))


if __name__ == "__main__":
    sys.exit(main())
