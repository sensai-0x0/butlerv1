#!/usr/bin/env python3
"""
Validate Butler ToolRegistry definitions and risk/approval policy.
Composes `butler-contracts/scripts/check_contracts.py` for schema validation.
"""

import argparse
import json
import subprocess
import sys
import tempfile
from pathlib import Path

SKILLS_ROOT = Path(__file__).resolve().parent.parent.parent
CONTRACTS_SCRIPT = SKILLS_ROOT / "butler-contracts" / "scripts" / "check_contracts.py"

CANONICAL_ALLOWLIST = {
    "llm.extract_structured_data": ("read", "none"),
    "llm.summarize": ("read", "none"),
    "llm.draft_document": ("low_risk_write", "preview_and_approval"),
    "llm.critique_draft": ("read", "none"),
    "llm.map_fields": ("low_risk_write", "preview_and_approval"),
    "notes.read_note": ("read", "context_consent"),
    "notes.search_notes": ("read", "context_consent"),
    "notes.create_note": ("low_risk_write", "preview_and_approval"),
    "notes.append_to_note": ("low_risk_write", "preview_and_approval"),
    "database.describe_schema": ("read", "connector_consent"),
    "database.query_records": ("read", "connector_consent"),
    "database.read_page": ("read", "connector_consent"),
    "database.create_page": ("high_risk_write", "explicit_approval"),
    "database.update_page_properties": ("high_risk_write", "explicit_approval"),
    "database.append_page_content": ("high_risk_write", "explicit_approval"),
    "web.capture_selection": ("read", "explicit_invocation"),
    "web.read_page_context": ("read", "explicit_invocation"),
    "web.open_url": ("read", "user_action"),
    "web.draft_content": ("low_risk_write", "preview_and_approval"),
    "goals.export_document": ("low_risk_write", "preview_and_approval"),
}

FORBIDDEN_TOOL_PREFIXES = ("email.send", "payment.", "database.delete", "shell.exec")


def check_via_contracts(tool_obj: dict) -> list[str]:
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as tf:
        json.dump(tool_obj, tf)
        temp_path = tf.name
    try:
        proc = subprocess.run(
            [sys.executable, str(CONTRACTS_SCRIPT), "--validate", "ToolMetadata", temp_path, "--json"],
            text=True,
            capture_output=True,
            check=False,
        )
        data = json.loads(proc.stdout) if proc.stdout.strip() else {"ok": False, "errors": [proc.stderr.strip()]}
        return [] if data.get("ok") else data.get("errors", ["Contract check failed"])
    finally:
        Path(temp_path).unlink(missing_ok=True)


def validate_tools(tools: list[dict]) -> list[str]:
    errors: list[str] = []
    for tool in tools:
        name = tool.get("name", "<unnamed>")
        if any(name.startswith(prefix) for prefix in FORBIDDEN_TOOL_PREFIXES):
            errors.append(f"Forbidden v1 tool detected: {name}")
            continue

        if name not in CANONICAL_ALLOWLIST:
            errors.append(f"Tool '{name}' is not in canonical v1 allow-list")
            continue

        expected_risk, _ = CANONICAL_ALLOWLIST[name]
        if tool.get("risk_level") != expected_risk:
            errors.append(f"Tool '{name}' risk_level={tool.get('risk_level')!r} != expected {expected_risk!r}")

        if expected_risk == "high_risk_write" and tool.get("approval_policy") in (None, "", "none"):
            errors.append(f"High-risk tool '{name}' must require explicit approval")

        errors.extend(check_via_contracts(tool))
    return errors


def synthetic_baseline() -> list[dict]:
    items = []
    for name, (risk, approval) in CANONICAL_ALLOWLIST.items():
        connector = name.split(".")[0]
        items.append(
            {
                "name": name,
                "connector": connector,
                "description": f"Canonical {name} tool",
                "input_schema": {"type": "object"},
                "output_schema": {"type": "object"},
                "risk_level": risk,
                "required_permissions": [],
                "approval_policy": approval,
                "retry_policy": {"maxRetries": 0},
                "timeout": 10000,
                "idempotency_behavior": "idempotent_key",
                "undo_strategy": "snapshot" if risk != "read" else "none",
                "rate_limit": {"rpm": 30},
                "authentication_requirements": [],
                "failure_states": ["validation_error", "rejected"],
            }
        )
    return items


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate Butler ToolRegistry")
    parser.add_argument("--registry", help="Optional path to JSON array of ToolMetadata definitions")
    parser.add_argument("--json", action="store_true", help="Emit JSON result")
    args = parser.parse_args()

    if args.registry:
        raw = json.loads(Path(args.registry).read_text(encoding="utf-8"))
        tools = raw if isinstance(raw, list) else raw.get("tools", [])
        source = args.registry
    else:
        tools = synthetic_baseline()
        source = "canonical-baseline"

    errors = validate_tools(tools)
    result = {
        "skill": "butler-tool-registry",
        "composedWith": ["butler-contracts"],
        "source": source,
        "toolCount": len(tools),
        "ok": len(errors) == 0,
        "errors": errors,
    }

    if args.json:
        print(json.dumps(result))
    else:
        if result["ok"]:
            print(f"PASS: Validated {len(tools)} tools ({source}) via butler-contracts.")
        else:
            for err in errors:
                print(f"FAIL: {err}", file=sys.stderr)

    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
