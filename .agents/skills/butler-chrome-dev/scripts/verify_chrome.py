#!/usr/bin/env python3
"""
Verify Butler Chrome MV3 extension against manifest bounds, DOM/keystroke
guardrails, shared contracts, bridge readiness, and optional bun build/tests.
Composes: chrome-guard.py, butler-contracts, butler-bridge-dev.
"""

import argparse
import json
import shutil
import subprocess
import sys
from pathlib import Path

AGENTS_DIR = Path(__file__).resolve().parent.parent.parent.parent
SKILLS_ROOT = AGENTS_DIR / "skills"
CHROME_GUARD = AGENTS_DIR / "hooks" / "chrome-guard.py"
CONTRACTS_SCRIPT = SKILLS_ROOT / "butler-contracts" / "scripts" / "check_contracts.py"
BRIDGE_SCRIPT = SKILLS_ROOT / "butler-bridge-dev" / "scripts" / "bridge_doctor.py"

ALLOWED_BASELINE_PERMS = {
    "activeTab",
    "scripting",
    "sidePanel",
    "contextMenus",
    "storage",
    "nativeMessaging",
}


def run_json_step(cmd: list[str]) -> tuple[bool, dict]:
    proc = subprocess.run(cmd, text=True, capture_output=True, check=False)
    try:
        data = json.loads(proc.stdout) if proc.stdout.strip() else {}
    except json.JSONDecodeError:
        data = {"rawStdout": proc.stdout.strip()}
    if proc.stderr.strip() and "errors" not in data:
        data["stderr"] = proc.stderr.strip()
    return proc.returncode == 0, data


def check_manifest_strict(chrome_dir: Path) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []

    if not chrome_dir.exists():
        warnings.append(f"{chrome_dir} not created yet (expected before M3 implementation)")
        return errors, warnings

    manifest_path = chrome_dir / "manifest.json"
    if not manifest_path.exists():
        wm_manifest = chrome_dir / "workflow-mirror" / "manifest.json"
        if wm_manifest.exists():
            manifest_path = wm_manifest
        elif (chrome_dir / "PRD.md").exists() and not (chrome_dir / "package.json").exists():
            warnings.append(f"{chrome_dir} contains PRD/scaffold; manifest.json not created yet (expected before Phase 1)")
            return errors, warnings
        else:
            errors.append(f"Missing {manifest_path}")
            return errors, warnings

    try:
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        perms = set(manifest.get("permissions") or [])
        unexpected = sorted(perms - ALLOWED_BASELINE_PERMS)
        if unexpected:
            errors.append(f"{manifest_path}: unexpected baseline permissions {unexpected} (keep outside baseline or use optional_host_permissions)")
        if "nativeMessaging" not in perms:
            warnings.append(f"{manifest_path}: nativeMessaging not enabled yet (required for Phase 2 butler-bridge)")
    except (OSError, json.JSONDecodeError) as exc:
        errors.append(f"{manifest_path}: invalid JSON ({exc})")

    return errors, warnings


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify Butler Chrome MV3 extension")
    parser.add_argument("--repo-root", default=".", help="Repository root")
    parser.add_argument("--run-tests", action="store_true", help="Run bun build/lint/test if package.json exists")
    parser.add_argument("--json", action="store_true", help="Emit JSON result")
    args = parser.parse_args()

    repo_root = Path(args.repo_root).resolve()
    chrome_dir = repo_root / "core" / "chrome"
    if not chrome_dir.exists() and (repo_root / "chrome").exists():
        chrome_dir = repo_root / "chrome"

    errors: list[str] = []
    warnings: list[str] = []

    m_errors, m_warnings = check_manifest_strict(chrome_dir)
    errors.extend(m_errors)
    warnings.extend(m_warnings)

    # 1. Static guardrail scan
    guard_proc = subprocess.run([sys.executable, str(CHROME_GUARD), "--scan", str(chrome_dir)], text=True, capture_output=True, check=False)
    if guard_proc.returncode != 0:
        errors.append(guard_proc.stderr.strip() or "chrome-guard scan failed")

    # 2. Compose butler-contracts
    ok_contracts, contracts_data = run_json_step([sys.executable, str(CONTRACTS_SCRIPT), "--repo-root", str(repo_root), "--json"])
    if not ok_contracts:
        errors.extend(contracts_data.get("errors", ["butler-contracts failed"]))

    # 3. Compose butler-bridge-dev
    ok_bridge, bridge_data = run_json_step([sys.executable, str(BRIDGE_SCRIPT), "--check-manifest", "--frame-selftest", "--json"])
    warnings.extend(bridge_data.get("warnings", []))
    if not ok_bridge:
        errors.extend(bridge_data.get("errors", ["butler-bridge-dev failed"]))

    # 4. Optional bun build, lint & test
    app_dir = chrome_dir / "workflow-mirror" if (chrome_dir / "workflow-mirror" / "package.json").exists() else chrome_dir
    pkg_json = app_dir / "package.json"
    if args.run_tests and pkg_json.exists():
        bun_bin = shutil.which("bun") or str(Path.home() / "Library/Application Support/reflex/bun/bin/bun")
        if not Path(bun_bin).exists() and not shutil.which("bun"):
            errors.append("bun binary not found (only bun is supported as package manager)")
        else:
            for script_name in ("build", "lint", "test"):
                pkg_data = json.loads(pkg_json.read_text(encoding="utf-8"))
                if script_name not in (pkg_data.get("scripts") or {}):
                    continue
                proc = subprocess.run([bun_bin, "run", "--cwd", str(app_dir), script_name], text=True, capture_output=True, check=False)
                if proc.returncode != 0:
                    errors.append(f"chrome bun run {script_name} failed:\n{proc.stdout}\n{proc.stderr}".strip())

    result = {
        "skill": "butler-chrome-dev",
        "composedWith": ["chrome-guard", "butler-contracts", "butler-bridge-dev"],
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
            print("PASS: Chrome MV3 checks passed.")
        else:
            for e in errors:
                print(f"FAIL: {e}", file=sys.stderr)

    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
