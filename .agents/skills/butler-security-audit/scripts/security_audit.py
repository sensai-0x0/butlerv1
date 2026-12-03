#!/usr/bin/env python3
"""
Composed security & privacy sweep for Butler:
  1. macOS + Chrome static guardrails (existing .agents/hooks guards, unchanged).
  2. Secret-shaped strings and forbidden files across tracked files.
  3. Engineering-intelligence storage must never be tracked.
  4. Claude Code hook wiring is valid JSON and points at existing scripts.

Emits {"ok", "errors", "warnings"} with --json, matching the other Butler skills.
"""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[4]
MAX_SCAN_BYTES = 2_000_000
FORBIDDEN_FILE_RE = re.compile(r"(^|/)\.env(\.[^/]+)?$|\.(pem|p12|key|keychain-db)$|(^|/)\.butler-intelligence/")
ENV_TEMPLATE_RE = re.compile(r"(^|/)\.env(\.[A-Za-z0-9_-]+)?\.(example|sample|template)$")
FALLBACK_SECRET_PATTERNS = (
    ("private_key", re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----")),
    ("github_token", re.compile(r"\bgh[pousr]_[A-Za-z0-9]{30,}")),
    ("google_key", re.compile(r"\bAIza[0-9A-Za-z_-]{35}\b")),
    ("anthropic_key", re.compile(r"\bsk-ant-[A-Za-z0-9_-]{16,}")),
    ("aws_access_key", re.compile(r"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b")),
)
GUARDS = (("macos-guard.py", "core/macos"), ("chrome-guard.py", "core/chrome"))


def secret_patterns() -> tuple:
    """Prefer the engineering-intelligence redaction patterns so both layers agree."""
    sys.path.insert(0, str(REPO_ROOT / "engineering-intelligence" / "src"))
    try:
        from butler_intelligence.ingestion.redaction import SECRET_PATTERNS
    except ImportError:
        return FALLBACK_SECRET_PATTERNS
    return tuple((name, pattern) for name, pattern in SECRET_PATTERNS if name != "assignment")


def tracked_files() -> list[str]:
    proc = subprocess.run(["git", "ls-files"], cwd=REPO_ROOT, capture_output=True, text=True, check=False)
    return proc.stdout.splitlines() if proc.returncode == 0 else []


def run_guards() -> list[str]:
    errors = []
    for script, target in GUARDS:
        guard = REPO_ROOT / ".agents" / "hooks" / script
        proc = subprocess.run(
            [sys.executable, str(guard), "--scan", str(REPO_ROOT / target)],
            capture_output=True, text=True, check=False,
        )
        if proc.returncode != 0:
            errors.extend(line for line in proc.stderr.splitlines() if line.strip())
    return errors


def scan_tracked(files: list[str]) -> list[str]:
    errors = []
    patterns = secret_patterns()
    for rel in files:
        if FORBIDDEN_FILE_RE.search(rel) and not ENV_TEMPLATE_RE.search(rel):
            errors.append(f"Forbidden tracked file: {rel}")
            continue
        path = REPO_ROOT / rel
        if not path.is_file() or path.stat().st_size > MAX_SCAN_BYTES:
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        for name, pattern in patterns:
            match = pattern.search(text)
            if match:
                line = text.count("\n", 0, match.start()) + 1
                errors.append(f"Possible {name} in {rel}:{line}")
    return errors


def check_hook_wiring() -> tuple[list[str], list[str]]:
    settings = REPO_ROOT / ".claude" / "settings.json"
    if not settings.exists():
        return [], ["No .claude/settings.json; Claude Code hooks are not wired."]
    try:
        data = json.loads(settings.read_text(encoding="utf-8"))
    except json.JSONDecodeError as exc:
        return [f".claude/settings.json is invalid JSON: {exc}"], []
    errors = []
    for event, groups in (data.get("hooks") or {}).items():
        for group in groups:
            for hook in group.get("hooks", []):
                for script in re.findall(r"\.claude/hooks/[\w.-]+\.py", hook.get("command", "")):
                    if not (REPO_ROOT / script).is_file():
                        errors.append(f"{event} hook points at missing script {script}")
    return errors, []


def main() -> int:
    parser = argparse.ArgumentParser(description="Butler composed security audit")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    files = tracked_files()
    errors = run_guards() + scan_tracked(files)
    hook_errors, warnings = check_hook_wiring()
    errors += hook_errors
    if not files:
        warnings.append("git ls-files returned nothing; tracked-file scan skipped.")

    result = {"skill": "butler-security-audit", "ok": not errors, "errors": errors, "warnings": warnings,
              "scannedFiles": len(files)}
    if args.json:
        print(json.dumps(result, indent=2))
    else:
        for w in warnings:
            print(f"WARN: {w}")
        for e in errors:
            print(f"FAIL: {e}", file=sys.stderr)
        print("SECURITY AUDIT:", "PASS" if result["ok"] else "FAIL", f"({len(files)} tracked files)")
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
