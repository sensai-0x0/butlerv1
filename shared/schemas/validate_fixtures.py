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
                for folder in ("runtime", "supervisor") for p in schemas_dir.glob(f"{folder}/*.schema.json")})
# The envelope lives with the bridge protocol; register it under its historical file name too,
# since its $id and the payload $refs are location-independent.
schemas["BridgeEnvelope.schema.json"] = json.loads((bridge_dir / "envelope.schema.json").read_text())
# Bridge payloads are referenced from the envelope's allOf by $id (".../schemas/bridge/<Type>.schema.json").
payload_files = sorted((bridge_dir / "payloads").glob("*.schema.json"))
payloads = [json.loads(p.read_text()) for p in payload_files]
# Payload schemas are also addressable as "bridge/<Type>.schema.json" for payload-level fixture sets.
schemas.update({f"bridge/{p.name}": json.loads(p.read_text()) for p in payload_files})
registry = Registry().with_resources(
    [(s["$id"], Resource.from_contents(s)) for s in schemas.values()] +
    [(name, Resource.from_contents(s)) for name, s in schemas.items()] +
    [(s["$id"], Resource.from_contents(s)) for s in payloads]
)


def check(schema_name: str, fixtures: pathlib.Path, kinds: tuple[str, ...] = ("valid", "invalid")) -> int:
    v = Draft202012Validator(schemas[schema_name], registry=registry)
    bad = 0
    for kind in kinds:
        for f in sorted((fixtures / kind).glob("*.json")):
            ok = not list(v.iter_errors(json.loads(f.read_text())))
            if ok != (kind == "valid"):  # invalid and invalid-payload must both fail
                bad += 1
                print(f"MISMATCH {fixtures.relative_to(repo)}/{kind}/{f.name}")
    return bad


bad = (
    check("BridgeEnvelope.schema.json", bridge_dir / "fixtures", ("valid", "invalid", "invalid-payload"))
    + check("bridge/WorkflowDraft.schema.json", bridge_dir / "fixtures/workflow-draft")
    + check("bridge/WorkflowDraftAck.schema.json", bridge_dir / "fixtures/workflow-draft-ack")
    + check("GoalBlueprint.schema.json", schemas_dir / "fixtures/goal-blueprint")
    + check("GoalInstance.schema.json", schemas_dir / "fixtures/goal-instance")
    + check("runtime/RuntimeEnvelope.schema.json", schemas_dir / "fixtures/runtime")
    + check("runtime/SuggestedGoalBlueprint.schema.json", schemas_dir / "fixtures/suggested-goal")
    # Supervisor (ADR-0020..0023): one fixture folder per schema, named after it.
    + sum(check(f"supervisor/{d.name}.schema.json", d)
          for d in sorted((schemas_dir / "fixtures/supervisor").iterdir()) if d.is_dir())
)
# The human-owned Supervisor policy must always satisfy its schema.
policy_errors = list(Draft202012Validator(schemas["supervisor/SupervisorPolicy.schema.json"], registry=registry)
                     .iter_errors(json.loads((repo / "docs/supervisor/policy.json").read_text())))
for error in policy_errors:
    print(f"POLICY docs/supervisor/policy.json: {error.message}")
bad += len(policy_errors)
print("PASS: all fixtures agree with schemas" if not bad else f"FAIL: {bad} mismatches")
sys.exit(1 if bad else 0)
