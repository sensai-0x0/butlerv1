#!/usr/bin/env python3
"""
Verify Butler macOS workspace against guardrails, Info.plist/entitlements,
shared contracts, bridge readiness, and optional Swift tests.
Composes: macos-guard.py, butler-contracts, butler-bridge-dev.
"""

import argparse
import json
import plistlib
import subprocess
import sys
from pathlib import Path

AGENTS_DIR = Path(__file__).resolve().parent.parent.parent.parent
SKILLS_ROOT = AGENTS_DIR / "skills"
MACOS_GUARD = AGENTS_DIR / "hooks" / "macos-guard.py"
CONTRACTS_SCRIPT = SKILLS_ROOT / "butler-contracts" / "scripts" / "check_contracts.py"
BRIDGE_SCRIPT = SKILLS_ROOT / "butler-bridge-dev" / "scripts" / "bridge_doctor.py"


def run_json_step(cmd: list[str]) -> tuple[bool, dict]:
    proc = subprocess.run(cmd, text=True, capture_output=True, check=False)
    try:
        data = json.loads(proc.stdout) if proc.stdout.strip() else {}
    except json.JSONDecodeError:
        data = {"rawStdout": proc.stdout.strip()}
    if proc.stderr.strip() and "errors" not in data:
        data["stderr"] = proc.stderr.strip()
    return proc.returncode == 0, data


def check_macos_configs(macos_dir: Path) -> tuple[list[str], list[str]]:
    errors: list[str] = []
    warnings: list[str] = []

    if not macos_dir.exists():
        warnings.append(f"{macos_dir} not created yet (expected before M1 implementation)")
        return errors, warnings

    ignored_parts = {".build", ".swiftpm", "DerivedData", ".git"}
    for plist_path in macos_dir.rglob("Info.plist"):
        if any(part in ignored_parts or part.endswith(".dSYM") for part in plist_path.parts):
            continue
        try:
            with plist_path.open("rb") as fh:
                plist = plistlib.load(fh)
            if plist.get("LSUIElement") is not True:
                errors.append(f"{plist_path}: LSUIElement must be true (menu-bar agent mode)")
        except Exception as exc:
            errors.append(f"{plist_path}: failed to parse plist ({exc})")

    core_dir = macos_dir / "Sources" / "ButlerCore"
    if core_dir.exists():
        for swift_file in core_dir.rglob("*.swift"):
            text = swift_file.read_text(encoding="utf-8", errors="ignore")
            if "import AppKit" in text or "import SwiftUI" in text:
                errors.append(f"{swift_file}: ButlerCore must remain pure Swift (no AppKit/SwiftUI imports)")

    return errors, warnings


def main() -> int:
    parser = argparse.ArgumentParser(description="Verify Butler macOS target")
    parser.add_argument("--repo-root", default=".", help="Repository root")
    parser.add_argument("--run-tests", action="store_true", help="Run swift test if macos/Package.swift exists")
    parser.add_argument("--json", action="store_true", help="Emit JSON result")
    args = parser.parse_args()

    repo_root = Path(args.repo_root).resolve()
    macos_dir = repo_root / "core" / "macos"
    if not macos_dir.exists() and (repo_root / "macos").exists():
        macos_dir = repo_root / "macos"

    errors: list[str] = []
    warnings: list[str] = []

    cfg_errors, cfg_warnings = check_macos_configs(macos_dir)
    errors.extend(cfg_errors)
    warnings.extend(cfg_warnings)

    # 1. Static guardrail scan
    guard_proc = subprocess.run([sys.executable, str(MACOS_GUARD), "--scan", str(macos_dir)], text=True, capture_output=True, check=False)
    if guard_proc.returncode != 0:
        errors.append(guard_proc.stderr.strip() or "macos-guard scan failed")

    # 2. Compose butler-contracts
    ok_contracts, contracts_data = run_json_step([sys.executable, str(CONTRACTS_SCRIPT), "--repo-root", str(repo_root), "--json"])
    if not ok_contracts:
        errors.extend(contracts_data.get("errors", ["butler-contracts failed"]))

    # 3. Compose butler-bridge-dev
    ok_bridge, bridge_data = run_json_step([sys.executable, str(BRIDGE_SCRIPT), "--check-manifest", "--frame-selftest", "--json"])
    warnings.extend(bridge_data.get("warnings", []))
    if not ok_bridge:
        errors.extend(bridge_data.get("errors", ["butler-bridge-dev failed"]))

    # 4. Optional swift test
    pkg = macos_dir / "Package.swift"
    if args.run_tests and pkg.exists():
        test_proc = subprocess.run(["swift", "test", "--package-path", str(macos_dir)], text=True, capture_output=True, check=False)
        if test_proc.returncode != 0:
            errors.append(f"swift test failed:\n{test_proc.stdout}\n{test_proc.stderr}".strip())

    result = {
        "skill": "butler-macos-dev",
        "composedWith": ["macos-guard", "butler-contracts", "butler-bridge-dev"],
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
            print("PASS: macOS checks passed.")
        else:
            for e in errors:
                print(f"FAIL: {e}", file=sys.stderr)

    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
