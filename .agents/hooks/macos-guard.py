#!/usr/bin/env python3
"""
macOS Guardrails Hook & Scanner for Butler / Workflow Mirror.

Modes:
  1. Antigravity PreToolUse hook (reads JSON payload from stdin, writes decision JSON to stdout).
  2. Standalone CLI repository scanner: `python3 macos-guard.py --scan [root_dir]`
"""

import argparse
import json
import os
import re
import sys
from pathlib import Path

MACOS_PATH_MARKERS = ("/macos/", "ButlerCore", "ButlerMacHost", "ButlerBridgeHost")
MACOS_EXTENSIONS = {".swift", ".plist", ".entitlements", ".xcconfig"}

DENY_PATTERNS = [
    (
        re.compile(r"\b(SCStream|CGWindowListCreateImage|CGDisplayStream|CGPreflightScreenCaptureAccess)\b"),
        "Passive screen capture APIs are forbidden in Butler macOS targets.",
    ),
    (
        re.compile(r"\b(AVAudioEngine|AVCaptureSession|AVAudioRecorder)\b"),
        "Passive microphone/audio monitoring APIs are forbidden in v1.",
    ),
    (
        EVENT_MONITOR_PATTERN := re.compile(r"\bCGEvent\.tapCreate\b|\bNSEvent\.addGlobalMonitorForEvents\b"),
        "Global event taps/monitors trigger invasive TCC prompts; use Carbon RegisterEventHotKey instead.",
    ),
    (
        re.compile(r"\bAXUIElementCreateSystemWide\b|\bAXIsProcessTrustedWithOptions\b"),
        "Ambient Accessibility UI automation/prompting violates zero-startup-TCC and official-API rules.",
    ),
    (
        re.compile(r"NSPasteboard\.general[^\n]*(Timer|while\s+true|DispatchQueue\.global)"),
        "Continuous clipboard polling is strictly forbidden.",
    ),
    (
        re.compile(r"\bNWListener\b[^\n]*(tcp|0\.0\.0\.0|127\.0\.0\.1|localhost)"),
        "butler-bridge must use a 0600 AF_UNIX socket (bridge.sock), not a TCP listener.",
    ),
    (
        re.compile(r"\b(print|NSLog|os_log)\s*\([^\n]*(apiKey|oauthToken|accessToken|password|clientSecret)"),
        "Never log plaintext credentials or tokens.",
    ),
    (
        re.compile(r"<key>com\.apple\.security\.app-sandbox</key>\s*<true/>", re.DOTALL),
        "Do not enable App Sandbox on Butler macOS / butler-bridge-host (breaks Native Messaging AF_UNIX IPC; use Hardened Runtime + Notarization).",
    ),
]

ASK_COMMAND_PATTERNS = [
    (
        re.compile(r"\b(codesign|xcrun\s+notarytool|spctl)\b"),
        "Signing/notarization command modifies binary trust attributes; confirm before running.",
    ),
]

DENY_COMMAND_PATTERNS = [
    (
        re.compile(r"/Library/Application Support/com\.apple\.TCC|\btccutil\s+reset\b"),
        "Manipulating system TCC state is forbidden.",
    ),
]


def is_macos_target(path_str: str) -> bool:
    if not path_str:
        return False
    norm = path_str.replace("\\", "/")
    if any(marker in norm for marker in MACOS_PATH_MARKERS) or norm.startswith("macos/"):
        return True
    return Path(norm).suffix.lower() in MACOS_EXTENSIONS


# ADR-0025: exactly one file may watch Control taps, with a flagsChanged-only global monitor.
FLAGS_ONLY_MONITOR_PATH = "desktop-popup/Sources/ButlerQuickBar/Hotkey/DoubleControlMonitor.swift"
GLOBAL_MONITOR_CALL = re.compile(r"\bNSEvent\.addGlobalMonitorForEvents\b")
FLAGS_ONLY_CALL = re.compile(r"\bNSEvent\.addGlobalMonitorForEvents\(\s*matching:\s*\.flagsChanged\s*\)")
EVENT_TAP_CALL = re.compile(r"\bCGEvent\.tapCreate\b")


def is_flags_only_monitor(text: str, path_str: str) -> bool:
    if not ("/" + path_str.replace("\\", "/")).endswith("/" + FLAGS_ONLY_MONITOR_PATH):
        return False
    if EVENT_TAP_CALL.search(text):
        return False
    calls = len(GLOBAL_MONITOR_CALL.findall(text))
    return calls > 0 and calls == len(FLAGS_ONLY_CALL.findall(text))


def inspect_text(text: str, path_str: str) -> tuple[str, str | None]:
    for pattern, reason in DENY_PATTERNS:
        if pattern is EVENT_MONITOR_PATTERN and is_flags_only_monitor(text, path_str):
            continue
        if pattern.search(text):
            return "deny", f"[macOS guardrail] {path_str}: {reason}"
    return "allow", None


def handle_hook() -> int:
    raw = sys.stdin.read().strip()
    if not raw:
        print(json.dumps({"decision": "allow"}))
        return 0

    try:
        payload = json.loads(raw)
    except json.JSONDecodeError:
        print(json.dumps({"decision": "allow"}))
        return 0

    tool_call = payload.get("toolCall") or {}
    tool_name = tool_call.get("name", "")
    args = tool_call.get("args") or {}

    if tool_name in ("write_file", "edit_file"):
        path_str = args.get("Path", "")
        if not is_macos_target(path_str):
            print(json.dumps({"decision": "allow"}))
            return 0
        text = args.get("Content") if tool_name == "write_file" else args.get("Replacement", "")
        decision, reason = inspect_text(text or "", path_str)
        out = {"decision": decision}
        if reason:
            out["reason"] = reason
        print(json.dumps(out))
        return 0

    if tool_name == "run_command":
        cmd = args.get("CommandLine", "")
        for pattern, reason in DENY_COMMAND_PATTERNS:
            if pattern.search(cmd):
                print(json.dumps({"decision": "deny", "reason": f"[macOS guardrail] {reason}"}))
                return 0
        for pattern, reason in ASK_COMMAND_PATTERNS:
            if pattern.search(cmd):
                print(json.dumps({"decision": "ask", "reason": f"[macOS guardrail] {reason}"}))
                return 0

    print(json.dumps({"decision": "allow"}))
    return 0


def scan_directory(root: Path) -> int:
    violations: list[str] = []
    if not root.exists():
        print(f"[macOS guardrail] Target directory not found (skipping): {root}")
        return 0

    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in {".git", ".build", "DerivedData", "node_modules"}]
        for filename in filenames:
            file_path = Path(dirpath) / filename
            if not is_macos_target(str(file_path)):
                continue
            try:
                content = file_path.read_text(encoding="utf-8", errors="ignore")
            except OSError:
                continue
            decision, reason = inspect_text(content, str(file_path))
            if decision == "deny" and reason:
                violations.append(reason)

    if violations:
        for v in violations:
            print(f"FAIL: {v}", file=sys.stderr)
        return 1

    print(f"PASS: macOS guardrails verified under {root}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Butler macOS guardrails hook & scanner")
    parser.add_argument("--scan", nargs="?", const="macos", help="Scan macOS source directory instead of reading stdin hook JSON")
    args = parser.parse_args()

    if args.scan is not None:
        return scan_directory(Path(args.scan))
    return handle_hook()


if __name__ == "__main__":
    sys.exit(main())
