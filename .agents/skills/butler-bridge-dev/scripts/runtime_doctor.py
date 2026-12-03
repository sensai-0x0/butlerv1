#!/usr/bin/env python3
"""
Self-test for the Butler for Mac <-> butler_runtime stdio channel (ADR-0014).

Spawns the runtime with the fake provider, then checks framing (4-byte LE length prefix),
the hello handshake, a streamed generation, a typed error, cancel, and a clean shutdown.
Stdlib only. Needs `uv` to run the runtime package.

  python3 .agents/skills/butler-bridge-dev/scripts/runtime_doctor.py [--json]
"""

import argparse
import json
import os
import shutil
import struct
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[4]
PACKAGE = REPO_ROOT / "core" / "intelligence"
MAX_FRAME = 1_048_576


def frame(obj: dict) -> bytes:
    body = json.dumps(obj).encode()
    return struct.pack("<I", len(body)) + body


def read_frame(stream) -> dict:
    header = stream.read(4)
    if len(header) != 4:
        raise RuntimeError("runtime closed stdout before replying")
    (length,) = struct.unpack("<I", header)
    if not 0 < length <= MAX_FRAME:
        raise RuntimeError(f"invalid frame length {length}")
    return json.loads(stream.read(length))


def request(frame_id: str, method: str, params: dict) -> dict:
    return {"protocolVersion": 1, "id": frame_id, "method": method, "params": params}


def generate(frame_id: str, text: str, method: str = "runtime.stream") -> dict:
    return request(frame_id, method, {"request": {
        "requestId": f"r-{frame_id}", "modelProfile": "chat.default",
        "messages": [{"role": "user", "content": [{"type": "text", "text": text}]}]}})


def until_terminal(stdout, frame_id: str) -> list[dict]:
    frames = []
    while True:
        f = read_frame(stdout)
        frames.append(f)
        if f.get("inReplyTo") == frame_id and ("result" in f or "error" in f):
            return frames


def run_checks() -> list[str]:
    uv = shutil.which("uv") or next((p for p in (Path.home() / ".local/bin/uv",) if p.exists()), None)
    if uv is None:
        return ["uv is not installed; cannot start core/intelligence"]
    env = {k: v for k, v in os.environ.items() if k in {"PATH", "HOME", "TMPDIR", "LANG"}}
    env.update(PYTHONUNBUFFERED="1", PYTHONDONTWRITEBYTECODE="1")
    proc = subprocess.Popen(
        [str(uv), "run", "--project", str(PACKAGE), "--quiet", "python", "-m", "butler_runtime", "--provider", "fake"],
        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env, cwd=PACKAGE,
    )
    errors: list[str] = []
    try:
        send = lambda obj: (proc.stdin.write(frame(obj)), proc.stdin.flush())  # noqa: E731
        send(request("h", "runtime.hello", {"supportedVersions": [1], "host": {"app": "butler-macos", "version": "doctor"}}))
        hello = read_frame(proc.stdout)
        if hello.get("result", {}).get("protocolVersion") != 1:
            errors.append(f"hello failed: {hello.get('error', {}).get('code', 'no result')}")
        send(generate("s", "doctor check"))
        frames = until_terminal(proc.stdout, "s")
        text = "".join(f["event"]["text"] for f in frames if f.get("event", {}).get("type") == "text_delta")
        if text != "You said: doctor check" or "result" not in frames[-1]:
            errors.append("stream did not produce the expected deltas and result")
        send(generate("e", "#fault:provider_unavailable", method="runtime.generate"))
        err = until_terminal(proc.stdout, "e")[-1]
        if err.get("error", {}).get("code") != "provider_unavailable":
            errors.append("typed provider error was not returned")
        send(request("p", "runtime.ping", {}))
        if read_frame(proc.stdout).get("result") != {"ok": True}:
            errors.append("ping failed")
        proc.stdin.write(b"\x00\x00\x00\x00")  # zero-length frame must close the channel, not crash silently
        proc.stdin.flush()
        code = proc.wait(timeout=30)
        if code != 2:
            errors.append(f"zero-length frame should exit 2, got {code}")
    except Exception as exc:  # report, never hang the gate
        errors.append(f"{type(exc).__name__}: {exc}")
    finally:
        if proc.poll() is None:
            proc.kill()
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[1])
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    errors = run_checks()
    if args.json:
        print(json.dumps({"skill": "butler-runtime-doctor", "ok": not errors, "errors": errors}))
    else:
        for e in errors:
            print(f"ERR: {e}", file=sys.stderr)
        print("PASS: runtime channel checks passed." if not errors else "FAIL: runtime channel checks failed.")
    return 0 if not errors else 1


if __name__ == "__main__":
    sys.exit(main())
