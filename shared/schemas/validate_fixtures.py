#!/usr/bin/env python3
"""
Validates every shared fixture against its JSON Schema (Draft 2020-12), including the
type-dependent payload rules in BridgeEnvelope.schema.json.

  python3 -m pip install jsonschema && python3 shared/schemas/validate_fixtures.py
"""
import json, pathlib, sys
from jsonschema import Draft202012Validator
from referencing import Registry, Resource
root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[2]) / "shared/schemas"
schemas = {p.name: json.loads(p.read_text()) for p in root.glob("*.schema.json")}
# Subfolder schemas (runtime/) are keyed by their folder-relative path; refs resolve via $id.
schemas.update({f"{p.parent.name}/{p.name}": json.loads(p.read_text()) for p in root.glob("runtime/*.schema.json")})
registry = Registry().with_resources(
    [(s["$id"], Resource.from_contents(s)) for s in schemas.values()] +
    [(name, Resource.from_contents(s)) for name, s in schemas.items()]
)
def check(schema_name, folder):
    v = Draft202012Validator(schemas[schema_name], registry=registry)
    bad = 0
    for kind in ("valid", "invalid"):
        for f in sorted((root / "fixtures" / folder / kind).glob("*.json")):
            ok = not list(v.iter_errors(json.loads(f.read_text())))
            if ok != (kind == "valid"):
                bad += 1
                print(f"MISMATCH {folder}/{kind}/{f.name}")
    return bad
bad = (
    check("BridgeEnvelope.schema.json", "bridge")
    + check("WorkflowDraft.schema.json", "workflow-draft")
    + check("WorkflowDraftAck.schema.json", "workflow-draft-ack")
    + check("runtime/RuntimeEnvelope.schema.json", "runtime")
    + check("runtime/GoalBlueprint.schema.json", "goal-blueprint")
)
print("PASS: all fixtures agree with schemas" if not bad else f"FAIL: {bad} mismatches")
sys.exit(1 if bad else 0)
