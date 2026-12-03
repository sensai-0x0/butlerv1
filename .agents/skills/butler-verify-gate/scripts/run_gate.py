#!/usr/bin/env python3
"""
Master verification orchestrator composing all Butler skills and AGENTS.md
governance checks (PROGRESS.md timestamp format and core planning docs).
"""

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

SKILLS_ROOT = Path(__file__).resolve().parent.parent.parent

TIMESTAMP_BULLET_RE = re.compile(r"^- `\[\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[+-]\d{2}:\d{2}\]` \*\*.+?\*\*")


def invoke_skill(name: str, script_rel: str, extra_args: list[str]) -> dict:
    script = SKILLS_ROOT / name / "scripts" / script_rel
    cmd = [sys.executable, str(script), *extra_args, "--json"]
    proc = subprocess.run(cmd, text=True, capture_output=True, check=False)
    try:
        data = json.loads(proc.stdout) if proc.stdout.strip() else {}
    except json.JSONDecodeError:
        data = {"ok": False, "errors": [f"Non-JSON output from {name}: {proc.stdout} {proc.stderr}"]}
    data.setdefault("skill", name)
    data["exitCode"] = proc.returncode
    return data


def check_goal_blueprints(repo_root: Path) -> dict:
    """Guided Goals: bundled blueprints are valid and match their YAML sources (ADR-0008)."""
    import shutil

    builder = repo_root / "shared" / "blueprints" / "build_blueprints.py"
    if not builder.exists():
        return {"skill": "goal-blueprints", "ok": True, "warnings": ["shared/blueprints not present"], "errors": []}
    uv = shutil.which("uv")
    if uv is None:
        return {"skill": "goal-blueprints", "ok": False, "warnings": [],
                "errors": ["uv is required to run build_blueprints.py --check (pyyaml, jsonschema)"]}
    cmd = [uv, "run", "--quiet", "--with", "pyyaml", "--with", "jsonschema", "python3", str(builder), "--check"]
    proc = subprocess.run(cmd, text=True, capture_output=True, check=False, cwd=repo_root)
    errors = [line for line in proc.stdout.splitlines() if line.startswith("FAIL")]
    if proc.returncode != 0 and not errors:
        errors = [proc.stderr.strip() or "build_blueprints.py --check failed"]
    return {"skill": "goal-blueprints", "ok": proc.returncode == 0, "warnings": [], "errors": errors}


def check_python_runtime(repo_root: Path, run_tests: bool) -> dict:
    """Product intelligence runtime (core/intelligence): ruff always, pytest + 80% coverage with --run-tests."""
    pkg = repo_root / "core" / "intelligence"
    result = {"skill": "intelligence-runtime", "ok": True, "warnings": [], "errors": []}
    if not pkg.exists():
        result["warnings"].append("core/intelligence not present; skipped")
        return result
    commands = [
        ["uv", "run", "--group", "dev", "ruff", "check", "src", "tests"],
        # Product evals (P7.3): fail below threshold or on a regression > 0.05 vs the previous run.
        ["uv", "run", "python", "-m", "butler_runtime.evals", "--provider", "fake"],
    ]
    if run_tests:
        commands.append(["uv", "run", "--group", "dev", "pytest", "--cov", "-q", "-p", "no:cacheprovider"])
    for cmd in commands:
        try:
            proc = subprocess.run(cmd, cwd=pkg, text=True, capture_output=True, check=False, timeout=900)
        except FileNotFoundError:
            result["ok"] = False
            result["errors"].append("uv is not installed; cannot verify core/intelligence")
            return result
        if proc.returncode != 0:
            result["ok"] = False
            tail = (proc.stdout + proc.stderr).strip().splitlines()[-5:]
            label = "evals" if "butler_runtime.evals" in cmd else cmd[4]
            result["errors"].append(f"{label} failed: " + " | ".join(tail))
    return result


def check_python_supervisor(repo_root: Path, run_tests: bool) -> dict:
    """Supervisor (core/intelligence/supervisor, ADR-0020): ruff and schema parity always; pytest with --run-tests."""
    pkg = repo_root / "core" / "intelligence" / "supervisor"
    result = {"skill": "supervisor", "ok": True, "warnings": [], "errors": []}
    if not (pkg / "pyproject.toml").exists():
        result["warnings"].append("core/intelligence/supervisor not present; skipped")
        return result
    commands = [
        ["uv", "run", "--group", "dev", "ruff", "check", "src", "tests"],
        # Committed shared/schemas/supervisor/*.schema.json must equal what the domain models export.
        ["uv", "run", "butler-supervisor-schemas", "--check"],
        # S6: protected evaluation datasets must match their committed SHA-256 manifest.
        ["uv", "run", "butler-supervisor-datasets", "--check"],
    ]
    if run_tests:
        commands.append(["uv", "run", "--group", "dev", "pytest", "--cov", "-q", "-p", "no:cacheprovider"])
        # S5: the labelled supervisor_reflection eval (detection, grounding, labels, privacy) must score 1.0.
        commands.append(["uv", "run", "butler-supervisor-eval"])
        # ADR-0027: every memory-loop scenario (periodicity, lifecycle, governance, consolidation) must pass.
        commands.append(["uv", "run", "python", "-m", "butler_supervisor.maintenance.evaluate"])
    for cmd in commands:
        try:
            proc = subprocess.run(cmd, cwd=pkg, text=True, capture_output=True, check=False, timeout=900)
        except FileNotFoundError:
            result["ok"] = False
            result["errors"].append("uv is not installed; cannot verify core/intelligence/supervisor")
            return result
        if proc.returncode != 0:
            result["ok"] = False
            tail = (proc.stdout + proc.stderr).strip().splitlines()[-5:]
            result["errors"].append(f"{cmd[2] if cmd[2] != '--group' else cmd[4]} failed: " + " | ".join(tail))
    return result


def check_governance(repo_root: Path) -> dict:
    errors: list[str] = []
    warnings: list[str] = []
    required_files = [
        "AGENTS.md",
        "plans/GOALS.md",
        "plans/MILESTONES.md",
        "plans/PROGRESS.md",
    ]
    optional_local_files = [
        "plans/ROADMAP.md",
        "plans/STACK.md",
    ]
    for rel in required_files:
        if not (repo_root / rel).exists():
            errors.append(f"Missing required governance/planning file: {rel}")
    for rel in optional_local_files:
        if not (repo_root / rel).exists():
            warnings.append(f"Optional local planning file not present (gitignored under plans/): {rel}")

    progress_path = repo_root / "plans" / "PROGRESS.md"
    entries = 0
    if progress_path.exists():
        for idx, line in enumerate(progress_path.read_text(encoding="utf-8").splitlines(), start=1):
            if line.startswith("- "):
                entries += 1
                if not TIMESTAMP_BULLET_RE.match(line):
                    errors.append(f"plans/PROGRESS.md:{idx}: bullet missing ISO-8601 timestamp prefix `[YYYY-MM-DDTHH:MM:SS+HH:MM]`")
        if entries == 0:
            errors.append("plans/PROGRESS.md contains zero timestamped entries.")

    return {
        "skill": "governance-check",
        "ok": len(errors) == 0,
        "progressEntries": entries,
        "warnings": warnings,
        "errors": errors,
    }


def main() -> int:
    parser = argparse.ArgumentParser(description="Run Butler composed verification gate")
    parser.add_argument("--repo-root", default=".", help="Repository root")
    parser.add_argument("--run-tests", action="store_true", help="Pass --run-tests to macOS & Chrome verifiers")
    parser.add_argument("--json", action="store_true", help="Emit structured JSON summary")
    args = parser.parse_args()

    repo_root = Path(args.repo_root).resolve()
    test_flags = ["--run-tests"] if args.run_tests else []

    steps = [
        invoke_skill("butler-contracts", "check_contracts.py", ["--repo-root", str(repo_root)]),
        invoke_skill("butler-tool-registry", "validate_registry.py", []),
        invoke_skill("butler-bridge-dev", "bridge_doctor.py", ["--check-manifest", "--frame-selftest"]),
        invoke_skill("butler-macos-dev", "verify_macos.py", ["--repo-root", str(repo_root), *test_flags]),
        invoke_skill("butler-chrome-dev", "verify_chrome.py", ["--repo-root", str(repo_root), *test_flags]),
        check_goal_blueprints(repo_root),
        invoke_skill("butler-memory-curation", "check_memory_files.py", ["--repo-root", str(repo_root)]),
        check_python_runtime(repo_root, args.run_tests),
        check_python_supervisor(repo_root, args.run_tests),
        *([invoke_skill("butler-bridge-dev", "runtime_doctor.py", [])] if args.run_tests else []),
        check_governance(repo_root),
    ]

    overall_ok = all(step.get("ok") for step in steps)
    summary = {
        "gate": "butler-verify-gate",
        "ok": overall_ok,
        "steps": steps,
    }

    if args.json:
        print(json.dumps(summary, indent=2))
    else:
        for step in steps:
            status = "PASS" if step.get("ok") else "FAIL"
            print(f"[{status}] {step['skill']}")
            for w in step.get("warnings", []):
                print(f"       WARN: {w}")
            for e in step.get("errors", []):
                print(f"       ERR:  {e}", file=sys.stderr)
        print("GATE RESULT:", "PASS" if overall_ok else "FAIL")

    return 0 if overall_ok else 1


if __name__ == "__main__":
    sys.exit(main())
