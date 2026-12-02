#!/usr/bin/env python3
"""
Validates every shared fixture against its JSON Schema (Draft 2020-12), including the
type-dependent payload rules in shared/bridge/envelope.schema.json.

  uv run --with jsonschema python3 shared/schemas/validate_fixtures.py
"""
import json, pathlib, sys
from jsonschema import Draft202012Validator
from referencing import Registry, Resource

repo = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[2])
schemas_dir = repo / "shared/schemas"
bridge_dir = repo / "shared/bridge"

schemas = {p.name: json.loads(p.read_text()) for p in schemas_dir.glob("*.schema.json")}
# Subfolder schemas (runtime/) are keyed by their folder-relative path; refs resolve via $id.
schemas.update({f"{p.parent.name}/{p.name}": json.loads(p.read_text())
                for p in schemas_dir.glob("runtime/*.schema.json")})
# The envelope lives with the bridge protocol; register it under its historical file name too,
# since its $id and the payload $refs are location-independent.
schemas["BridgeEnvelope.schema.json"] = json.loads((bridge_dir / "envelope.schema.json").read_text())
# Bridge payloads are referenced from the envelope's allOf by $id (".../schemas/bridge/<Type>.schema.json").
payloads = [json.loads(p.read_text()) for p in (bridge_dir / "payloads").glob("*.schema.json")]
registry = Registry().with_resources(
    [(s["$id"], Resource.from_contents(s)) for s in schemas.values()] +
    [(name, Resource.from_contents(s)) for name, s in schemas.items()] +
    [(s["$id"], Resource.from_contents(s)) for s in payloads]
)


def check(schema_name: str, fixtures: pathlib.Path) -> int:
    v = Draft202012Validator(schemas[schema_name], registry=registry)
    bad = 0
    for kind in ("valid", "invalid"):
        for f in sorted((fixtures / kind).glob("*.json")):
            ok = not list(v.iter_errors(json.loads(f.read_text())))
            if ok != (kind == "valid"):
                bad += 1
                print(f"MISMATCH {fixtures.relative_to(repo)}/{kind}/{f.name}")
    return bad


bad = (
    check("BridgeEnvelope.schema.json", bridge_dir / "fixtures")
    + check("WorkflowDraft.schema.json", schemas_dir / "fixtures/workflow-draft")
    + check("WorkflowDraftAck.schema.json", schemas_dir / "fixtures/workflow-draft-ack")
    + check("GoalBlueprint.schema.json", schemas_dir / "fixtures/goal-blueprint")
    + check("GoalInstance.schema.json", schemas_dir / "fixtures/goal-instance")
    + check("runtime/RuntimeEnvelope.schema.json", schemas_dir / "fixtures/runtime")
    + check("runtime/SuggestedGoalBlueprint.schema.json", schemas_dir / "fixtures/suggested-goal")
)
print("PASS: all fixtures agree with schemas" if not bad else f"FAIL: {bad} mismatches")
sys.exit(1 if bad else 0)
