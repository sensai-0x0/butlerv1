"""Developer-only harness: one real model call outside Butler for Mac.

    BUTLER_RUNTIME_DEV_KEY_FILE=~/.config/butler/anthropic.key \
        uv run python -m butler_runtime.dev_call "Say hello"

The key is read from a file that must be mode 0600 and owned by you. It is never taken from argv.
"""

from __future__ import annotations

import asyncio
import os
import stat
import sys
from pathlib import Path

from butler_runtime.api.errors import RuntimeFault
from butler_runtime.api.events import DoneEvent, TextDelta
from butler_runtime.api.messages import ModelRequest
from butler_runtime.providers.anthropic import AnthropicProvider
from butler_runtime.providers.base import CapabilityRegistry
from butler_runtime.runtime.model_router import ANTHROPIC_PROFILES, ModelRouter

KEY_FILE_ENV = "BUTLER_RUNTIME_DEV_KEY_FILE"


def read_key_file(path: Path) -> str:
    info = path.stat()
    if stat.S_IMODE(info.st_mode) & 0o077:
        raise PermissionError(f"{path} must not be readable by group or others (chmod 600)")
    if info.st_uid != os.getuid():
        raise PermissionError(f"{path} must be owned by the current user")
    key = path.read_text(encoding="utf-8").strip()
    if not key:
        raise ValueError(f"{path} is empty")
    return key


async def call(prompt: str, key_path: Path) -> int:
    async def credentials(_: str) -> str:
        return read_key_file(key_path)

    router = ModelRouter(ANTHROPIC_PROFILES, CapabilityRegistry({"anthropic": AnthropicProvider()}))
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
    return 0


def main(argv: list[str] | None = None) -> int:
    args = sys.argv[1:] if argv is None else argv
    key_file = os.environ.get(KEY_FILE_ENV)
    if not args or not key_file:
        print(__doc__, file=sys.stderr)
        return 2
    return asyncio.run(call(" ".join(args), Path(key_file).expanduser()))


if __name__ == "__main__":
    sys.exit(main())
