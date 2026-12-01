#!/usr/bin/env python3
"""
Diagnose and test butler-bridge Native Messaging manifest, socket security,
and 4-byte LE length-prefixed JSON framing.
Composes `butler-contracts/scripts/check_contracts.py`.
"""

import argparse
import json
import os
import stat
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

SKILLS_ROOT = Path(__file__).resolve().parent.parent.parent
CONTRACTS_SCRIPT = SKILLS_ROOT / "butler-contracts" / "scripts" / "check_contracts.py"

DEFAULT_MANIFEST = Path.home() / "Library/Application Support/Google/Chrome/NativeMessagingHosts/com.metacogna.butler.bridge.json"
DEFAULT_SUPPORT_DIR = Path.home() / "Library/Application Support/Butler"


def validate_envelope_via_contracts(envelope: dict) -> list[str]:
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as tf:
        json.dump(envelope, tf)
        temp_path = tf.name
    try:
        proc = subprocess.run(
            [sys.executable, str(CONTRACTS_SCRIPT), "--validate", "BridgeEnvelope", temp_path, "--json"],
            text=True,
            capture_output=True,
            check=False,
        )
        data = json.loads(proc.stdout) if proc.stdout.strip() else {"ok": False, "errors": [proc.stderr.strip()]}
        return [] if data.get("ok") else data.get("errors", ["Contract check failed"])
    finally:
        Path(temp_path).unlink(missing_ok=True)


def encode_native_frame(obj: dict) -> bytes:
    raw = json.dumps(obj, separators=(",", ":")).encode("utf-8")
    return struct.pack("<I", len(raw)) + raw


def decode_native_frame(buf: bytes) -> dict:
    if len(buf) < 4:
        raise ValueError("Frame shorter than 4-byte length prefix")
    length = struct.unpack("<I", buf[:4])[0]
    payload = buf[4 : 4 + length]
    if len(payload) != length:
        raise ValueError(f"Truncated frame: expected {length} bytes, got {len(payload)}")
    return json.loads(payload.decode("utf-8"))


def check_manifest(manifest_path: Path, support_dir: Path, strict_installed: bool = False) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []

    if not manifest_path.exists():
        msg = f"Native Messaging manifest not yet installed at {manifest_path} (expected prior to M2/M3)"
        if strict_installed:
            errors.append(msg)
        else:
            warnings.append(msg)
    else:
        try:
            data = json.loads(manifest_path.read_text(encoding="utf-8"))
            if data.get("name") != "com.metacogna.butler.bridge":
                errors.append(f"Unexpected host name: {data.get('name')!r}")
            if data.get("type") != "stdio":
                errors.append(f"Native Messaging type must be 'stdio', got {data.get('type')!r}")
            origins = data.get("allowed_origins") or []
            if not origins or any("*" in o for o in origins):
                errors.append("allowed_origins must pin explicit chrome-extension://<id>/ origins without wildcards")
            host_path = Path(data.get("path", ""))
            if not host_path.exists():
                errors.append(f"Helper binary missing at {host_path}")
        except (OSError, json.JSONDecodeError) as exc:
            errors.append(f"Invalid manifest JSON: {exc}")

    if support_dir.exists():
        mode = stat.S_IMODE(support_dir.stat().st_mode)
        if mode & 0o077:
            errors.append(f"{support_dir} mode {oct(mode)} is too permissive; must be 0700")
        sock = support_dir / "bridge.sock"
        if sock.exists():
            smode = stat.S_IMODE(sock.stat().st_mode)
            if smode & 0o077:
                errors.append(f"{sock} mode {oct(smode)} is too permissive; must be 0600")

    return errors, warnings


def frame_selftest() -> list[str]:
    hello = {
        "protocolVersion": 1,
        "msgId": "selftest-1",
        "sourceClient": "chrome",
        "generation": 1,
        "sentAtMs": 0,
        "type": "hello",
        "payload": {"extensionVersion": "0.1.0"},
    }
    framed = encode_native_frame(hello)
    decoded = decode_native_frame(framed)
    errors = validate_envelope_via_contracts(decoded)
    if decoded != hello:
        errors.append("Decoded Native Messaging frame did not match input")
    return errors


def ping_host(host_bin: Path) -> list[str]:
    if not host_bin.exists():
        return [f"Host binary not found: {host_bin}"]
    hello = {
        "protocolVersion": 1,
        "msgId": "ping-1",
        "sourceClient": "chrome",
        "generation": 1,
        "sentAtMs": 0,
        "type": "hello",
        "payload": {},
    }
    proc = subprocess.run([str(host_bin)], input=encode_native_frame(hello), capture_output=True, timeout=5, check=False)
    if proc.returncode != 0:
        return [f"Host exited with {proc.returncode}: {proc.stderr.decode('utf-8', 'ignore')}"]
    try:
        reply = decode_native_frame(proc.stdout)
    except Exception as exc:
        return [f"Invalid reply frame: {exc}"]
    return validate_envelope_via_contracts(reply)


def main() -> int:
    parser = argparse.ArgumentParser(description="Butler bridge diagnostics & framing validator")
    parser.add_argument("--check-manifest", action="store_true", help="Check Native Messaging manifest & socket permissions")
    parser.add_argument("--strict", action="store_true", help="Fail if Native Messaging manifest is not yet installed")
    parser.add_argument("--frame-selftest", action="store_true", help="Verify 4-byte LE framing & BridgeEnvelope contract")
    parser.add_argument("--ping-host", help="Send a hello frame to a butler-bridge-host binary")
    parser.add_argument("--manifest", default=str(DEFAULT_MANIFEST), help="Override Native Messaging manifest path")
    parser.add_argument("--support-dir", default=str(DEFAULT_SUPPORT_DIR), help="Override Butler Application Support dir")
    parser.add_argument("--json", action="store_true", help="Emit JSON output")
    args = parser.parse_args()

    run_all = not (args.check_manifest or args.frame_selftest or args.ping_host)
    errors: list[str] = []
    warnings: list[str] = []

    if args.check_manifest or run_all:
        e, w = check_manifest(Path(args.manifest), Path(args.support_dir), strict_installed=args.strict)
        errors.extend(e)
        warnings.extend(w)

    if args.frame_selftest or run_all:
        errors.extend(frame_selftest())

    if args.ping_host:
        errors.extend(ping_host(Path(args.ping_host)))

    result = {
        "skill": "butler-bridge-dev",
        "composedWith": ["butler-contracts"],
        "ok": len(errors) == 0,
        "warnings": warnings,
        "errors": errors,
    }

    if args.json:
        print(json.dumps(result))
    else:
        for w in warnings:
            print(f"WARN: {w}")
        if result["ok"]:
            print("PASS: butler-bridge checks passed.")
        else:
            for e in errors:
                print(f"FAIL: {e}", file=sys.stderr)

    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
