"""End-to-end: spawn the real runtime process and speak frames over its stdio."""

from __future__ import annotations

import asyncio
import json
import os
import sys
from pathlib import Path

import pytest

from butler_runtime.__main__ import build_router, parse_args
from butler_runtime.api.framing import encode_frame, read_frame
from butler_runtime.dev_call import main as dev_main

SRC = Path(__file__).resolve().parents[1] / "src"


async def spawn(*args: str) -> asyncio.subprocess.Process:
    env = {"PATH": os.environ.get("PATH", ""), "PYTHONPATH": str(SRC), "PYTHONUNBUFFERED": "1"}
    return await asyncio.create_subprocess_exec(
        sys.executable, "-m", "butler_runtime", *args,
        stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE, env=env,
    )


async def request(proc, frame: dict) -> None:
    proc.stdin.write(encode_frame(frame))
    await proc.stdin.drain()


async def next_frame(proc) -> dict:
    async with asyncio.timeout(10):
        return json.loads(await read_frame(proc.stdout))


async def test_process_handshake_stream_and_shutdown() -> None:
    proc = await spawn("--provider", "fake")
    await request(proc, {"protocolVersion": 1, "id": "h", "method": "runtime.hello",
                         "params": {"supportedVersions": [1], "host": {"app": "butler-macos", "version": "t"}}})
    assert (await next_frame(proc))["result"]["protocolVersion"] == 1
    await request(proc, {"protocolVersion": 1, "id": "s", "method": "runtime.stream", "params": {"request": {
        "requestId": "r", "modelProfile": "chat.default",
        "messages": [{"role": "user", "content": [{"type": "text", "text": "hi there"}]}]}}})
    frames = []
    while True:
        frame = await next_frame(proc)
        frames.append(frame)
        if "result" in frame or "error" in frame:
            break
    assert frames[-1]["result"]["response"]["content"] == "You said: hi there"
    await request(proc, {"protocolVersion": 1, "id": "q", "method": "runtime.shutdown", "params": {}})
    assert (await next_frame(proc))["result"] == {"ok": True}
    assert await asyncio.wait_for(proc.wait(), 10) == 0
    stderr = (await proc.stderr.read()).decode()
    assert "hi there" not in stderr  # content never reaches diagnostics


async def test_process_exits_cleanly_on_eof_and_nonzero_on_bad_frame() -> None:
    proc = await spawn("--provider", "fake")
    proc.stdin.close()
    assert await asyncio.wait_for(proc.wait(), 10) == 0
    proc = await spawn("--provider", "fake")
    proc.stdin.write((0).to_bytes(4, "little"))
    proc.stdin.close()
    assert await asyncio.wait_for(proc.wait(), 10) == 2


def test_build_router_variants(tmp_path) -> None:
    assert build_router(parse_args(["--provider", "fake"])).capabilities()[0].provider == "fake"
    models = {c.model for c in build_router(parse_args(["--provider", "cloud"])).capabilities()}
    assert {"claude-haiku-5-5", "claude-opus-5-5"} <= models and "gemini-2.5-flash" not in models
    both = build_router(parse_args(["--provider", "cloud", "--providers", "anthropic,gemini", "--fast-provider",
                                    "gemini"]))
    assert both.resolve("summarize.fast", lambda _: None, None).context.model == "gemini-2.5-flash"
    with pytest.raises(ValueError):
        build_router(parse_args(["--provider", "cloud", "--providers", "openai"]))
    profiles = tmp_path / "p.json"
    profiles.write_text(json.dumps({"chat.default": {"provider": "fake", "model": "m2", "maxOutputTokens": 9}}))
    router = build_router(parse_args(["--provider", "fake", "--profiles", str(profiles)]))
    assert "m2" in {c.model for c in router.capabilities()}


def test_dev_call_without_arguments_prints_usage() -> None:
    assert dev_main([]) == 2


# --- diagnostics level from config/*.yaml (logging.runtime), passed by Butler for Mac -----------


def test_log_level_flag_defaults_to_info_and_is_closed() -> None:
    import logging

    from butler_runtime import diagnostics

    assert parse_args(["--provider", "fake"]).log_level == "info"
    assert parse_args(["--provider", "fake", "--log-level", "debug"]).log_level == "debug"
    with pytest.raises(SystemExit):
        parse_args(["--provider", "fake", "--log-level", "verbose"])
    assert diagnostics.level_from_name("warning") == logging.WARNING
    assert diagnostics.level_from_name("debug") == logging.DEBUG
    with pytest.raises(ValueError):
        diagnostics.level_from_name("trace")
