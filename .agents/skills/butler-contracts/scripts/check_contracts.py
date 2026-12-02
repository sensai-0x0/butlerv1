#!/usr/bin/env python3
"""
Validate Butler / Workflow Mirror canonical JSON contracts and payloads.
Designed to be called standalone or composed by sibling skill scripts.
"""

import argparse
import json
import sys
from pathlib import Path

SKILL_DIR = Path(__file__).resolve().parent.parent
CANONICAL_PATH = SKILL_DIR / "resources" / "canonical-schemas.json"


def load_canonical() -> dict:
    return json.loads(CANONICAL_PATH.read_text(encoding="utf-8"))


def validate_payload(entity_name: str, payload: dict, canonical: dict) -> list[str]:
    spec = canonical.get("entities", {}).get(entity_name)
    if not spec:
        return [f"Unknown entity contract: {entity_name}"]

    errors: list[str] = []
    for field in spec.get("required", []):
        if field not in payload:
            errors.append(f"{entity_name}: missing required field '{field}'")

    for field, allowed in spec.get("enums", {}).items():
        if field in payload and payload[field] not in allowed:
            errors.append(f"{entity_name}.{field}: value {payload[field]!r} not in {allowed}")

    if entity_name == "BridgeEnvelope" and payload.get("protocolVersion") != 1:
        errors.append(f"BridgeEnvelope.protocolVersion: expected 1, got {payload.get('protocolVersion')!r}")

    return errors


def check_shared_schemas(repo_root: Path, canonical: dict) -> tuple[bool, list[str]]:
    errors: list[str] = []
    entities = canonical.get("entities", {})
    if not entities:
        errors.append("Canonical schema file has no entities defined.")

    # Domain entities live in shared/schemas; the bridge protocol lives in shared/bridge.
    schema_files = sorted((repo_root / "shared" / "schemas").glob("*.json")) + sorted(
        (repo_root / "shared" / "bridge").glob("*.schema.json")
    )
    seen: set[str] = set()
    for json_file in schema_files:
        try:
            data = json.loads(json_file.read_text(encoding="utf-8"))
        except json.JSONDecodeError as exc:
            errors.append(f"{json_file}: invalid JSON ({exc})")
            continue
        name = data.get("title") or json_file.stem
        seen.add(name)
        if name in entities:
            props = set((data.get("properties") or {}).keys())
            req = set(data.get("required") or [])
            expected = set(entities[name]["required"])
            missing = sorted(expected - (props | req))
            if missing:
                errors.append(f"{json_file}: missing canonical fields {missing}")
            for field, allowed in entities[name].get("enums", {}).items():
                declared = ((data.get("properties") or {}).get(field) or {}).get("enum")
                if declared is not None and sorted(declared) != sorted(allowed):
                    errors.append(f"{json_file}: enum '{field}' differs from canonical contract")

    if "BridgeEnvelope" not in seen:
        errors.append("BridgeEnvelope schema not found (expected shared/bridge/envelope.schema.json)")

    errors.extend(check_bridge_payloads(repo_root))
    return len(errors) == 0, errors


def check_bridge_payloads(repo_root: Path) -> list[str]:
    """Every bridge payload schema parses and is closed (unknown fields are rejected)."""
    payloads = repo_root / "shared" / "bridge" / "payloads"
    if not payloads.exists():
        return [f"{payloads}: bridge payload schemas missing"]
    errors: list[str] = []
    for schema_file in sorted(payloads.glob("*.schema.json")):
        try:
            data = json.loads(schema_file.read_text(encoding="utf-8"))
        except json.JSONDecodeError as exc:
            errors.append(f"{schema_file}: invalid JSON ({exc})")
            continue
        if data.get("additionalProperties") is not False:
            errors.append(f"{schema_file}: payload schemas must set additionalProperties: false")
    return errors


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate Butler contracts and payloads")
    parser.add_argument("--repo-root", default=".", help="Repository root path")
    parser.add_argument("--validate", nargs=2, metavar=("ENTITY", "FILE"), help="Validate a JSON payload file against ENTITY")
    parser.add_argument("--json", action="store_true", help="Emit JSON result for tool composition")
    args = parser.parse_args()

    canonical = load_canonical()
    repo_root = Path(args.repo_root).resolve()
    errors: list[str] = []

    ok_shared, shared_errors = check_shared_schemas(repo_root, canonical)
    errors.extend(shared_errors)

    if args.validate:
        entity, file_path = args.validate
        try:
            payload = json.loads(Path(file_path).read_text(encoding="utf-8"))
            if not isinstance(payload, dict):
                errors.append(f"{file_path}: top-level JSON value must be an object")
            else:
                errors.extend(validate_payload(entity, payload, canonical))
        except (OSError, json.JSONDecodeError) as exc:
            errors.append(f"{file_path}: {exc}")

    result = {
        "skill": "butler-contracts",
        "ok": len(errors) == 0,
        "entitiesChecked": sorted(canonical.get("entities", {}).keys()),
        "errors": errors,
    }

    if args.json:
        print(json.dumps(result))
    else:
        if result["ok"]:
            print(f"PASS: {len(result['entitiesChecked'])} canonical Butler contracts verified.")
        else:
            for err in errors:
                print(f"FAIL: {err}", file=sys.stderr)

    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())
