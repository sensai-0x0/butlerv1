#!/usr/bin/env python3
"""
Chrome MV3 Guardrails Hook & Scanner for Butler / Workflow Mirror.

Modes:
  1. Antigravity PreToolUse hook (reads JSON payload from stdin, writes decision JSON to stdout).
  2. Standalone CLI repository scanner: `python3 chrome-guard.py --scan [root_dir]`
"""

import argparse
import json
import os
import re
import sys
from pathlib import Path

CHROME_PATH_MARKERS = ("/chrome/", "/extension/")
CHROME_EXTENSIONS = {".ts", ".tsx", ".js", ".jsx", ".html", ".json"}
FORBIDDEN_MV3_PERMISSIONS = {"tabs", "cookies", "webRequest", "webRequestBlocking", "clipboardRead", "<all_urls>"}

DENY_CODE_PATTERNS = [
    (
        re.compile(r"\beval\s*\(|\bnew\s+Function\s*\("),
        "MV3 strictly forbids eval() and dynamic code execution via new Function().",
    ),
    (
        re.compile(r"\bchrome\.tabs\.executeScript\b"),
        "MV2 chrome.tabs.executeScript is forbidden; use MV3 chrome.scripting.executeScript with activeTab.",
    ),
    (
        re.compile(r"\bdocument\.execCommand\s*\("),
        "document.execCommand is deprecated/unsafe; never mutate host editors directly.",
    ),
    (
        re.compile(r"(https?|wss?)://(localhost|127\.0\.0\.1|0\.0\.0\.0)"),
        "Do not connect to localhost HTTP/WebSocket ports; use chrome.runtime.connectNative('com.metacogna.butler.bridge').",
    ),
    (
        re.compile(r"addEventListener\s*\(\s*['\"](keydown|input|compositionupdate|selectionchange)['\"]"),
        "Do not attach synchronous detection/UI triggers to keystroke, IME composition, or drag-selection events.",
    ),
    (
        re.compile(r"\.innerHTML\s*=|insertAdjacentHTML\s*\(|createElement\s*\(\s*['\"](span|mark)['\"]\s*\).*surroundContents"),
        "Never inject persistent wrapper DOM nodes into host/editable pages; use CSS.highlights instead.",
    ),
]


def is_chrome_target(path_str: str) -> bool:
    if not path_str:
        return False
    norm = path_str.replace("\\", "/")
    if Path(norm).name == "manifest.json" and ("/chrome/" in norm or norm == "manifest.json" or "/extension/" in norm):
        return True
    if any(marker in norm for marker in CHROME_PATH_MARKERS) or norm.startswith("chrome/"):
        return Path(norm).suffix.lower() in CHROME_EXTENSIONS
    return False


def inspect_manifest(text: str, path_str: str) -> tuple[str, str | None]:
    try:
        data = json.loads(text)
    except json.JSONDecodeError:
        return "allow", None

    if data.get("manifest_version") not in (None, 3):
        return "deny", f"[Chrome guardrail] {path_str}: manifest_version must be 3."

    perms = set(data.get("permissions") or [])
    host_perms = set(data.get("host_permissions") or [])
    bad_perms = (perms | host_perms) & FORBIDDEN_MV3_PERMISSIONS
    if bad_perms:
        return "deny", f"[Chrome guardrail] {path_str}: Forbidden MV3 permissions found: {sorted(bad_perms)}"

    if any("*" in hp and ("*://*/*" in hp or "<all_urls>" in hp) for hp in host_perms):
        return "deny", f"[Chrome guardrail] {path_str}: Broad host_permissions are forbidden in v1; use activeTab or narrow optional_host_permissions."

    return "allow", None


def inspect_text(text: str, path_str: str) -> tuple[str, str | None]:
    if Path(path_str).name == "manifest.json":
        decision, reason = inspect_manifest(text, path_str)
        if decision != "allow":
            return decision, reason

    for pattern, reason in DENY_CODE_PATTERNS:
        if pattern.search(text):
            return "deny", f"[Chrome guardrail] {path_str}: {reason}"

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
        if not is_chrome_target(path_str):
            print(json.dumps({"decision": "allow"}))
            return 0
        text = args.get("Content") if tool_name == "write_file" else args.get("Replacement", "")
        decision, reason = inspect_text(text or "", path_str)
        out = {"decision": decision}
        if reason:
            out["reason"] = reason
        print(json.dumps(out))
        return 0

    print(json.dumps({"decision": "allow"}))
    return 0


def scan_directory(root: Path) -> int:
    violations: list[str] = []
    if not root.exists():
        print(f"[Chrome guardrail] Target directory not found (skipping): {root}")
        return 0

    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in {".git", "node_modules", "dist", "build", ".output", ".wxt"}]
        for filename in filenames:
            file_path = Path(dirpath) / filename
            if not is_chrome_target(str(file_path)):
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

    print(f"PASS: Chrome MV3 guardrails verified under {root}")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="Butler Chrome MV3 guardrails hook & scanner")
    parser.add_argument("--scan", nargs="?", const="chrome", help="Scan Chrome source directory instead of reading stdin hook JSON")
    args = parser.parse_args()

    if args.scan is not None:
        return scan_directory(Path(args.scan))
    return handle_hook()


if __name__ == "__main__":
    sys.exit(main())
