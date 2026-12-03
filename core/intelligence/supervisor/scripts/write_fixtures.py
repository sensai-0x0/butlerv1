"""Write shared/schemas/fixtures/supervisor/<Schema>/{valid,invalid}/*.json from tests/factories.py.

Invalid fixtures break a rule JSON Schema can see (missing field, bad enum, pattern, extra key, bound), so they
fail both the schema and the Pydantic models. Hash and cross-field rules are covered by pytest instead.
"""

import copy
import json
import pathlib
import shutil
import sys

# Usage (from core/intelligence/supervisor): uv run python scripts/write_fixtures.py
repo = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else pathlib.Path(__file__).resolve().parents[4]
sys.path[:0] = [str(repo / "core/intelligence/supervisor/tests"), str(repo / "core/intelligence/supervisor/src")]
import factories as f  # noqa: E402
from butler_supervisor.domain.primitives import sha256_hex  # noqa: E402

root = repo / "shared/schemas/fixtures/supervisor"
if root.exists():
    shutil.rmtree(root)


def put(schema, kind, name, data):
    d = root / schema / kind
    d.mkdir(parents=True, exist_ok=True)
    (d / f"{name}.json").write_text(json.dumps(data, indent=2) + "\n")


def mutate(base, fn):
    data = copy.deepcopy(base)
    fn(data)
    return data


# SupervisorEvent: one valid fixture per event type.
for event_type in f.PAYLOADS:
    put("SupervisorEvent", "valid", event_type.replace(".", "_"), f.event(event_type))


def rehash(event):
    event["payload_hash"] = sha256_hex(event["payload"])


def free_text(e):
    e["payload"]["note"] = "the user asked about pricing"
    rehash(e)


def bad_payload_type(e):
    e["payload"]["latency_ms"] = "fast"
    rehash(e)


def prose_id(e):
    e["correlation_id"] = "what the user typed"


def unknown_tier(e):
    e["payload"]["memory_tiers_queried"] = ["normative"]
    rehash(e)


event_invalid = {
    "payload_free_text_key": (f.event("model.call"), free_text),
    "payload_wrong_type": (f.event("model.call"), bad_payload_type),
    "unknown_event_type": (f.event("model.call"), lambda e: e.update(event_type="model.prompt")),
    "id_with_spaces": (f.event("model.call"), prose_id),
    "missing_payload_hash": (f.event("model.call"), lambda e: e.pop("payload_hash")),
    "missing_occurred_at": (f.event("model.call"), lambda e: e.pop("occurred_at")),
    "reflection_unknown_tier": (f.event("turn.reflection"), unknown_tier),
    "payload_of_other_type": (f.event("model.call"), lambda e: e.update(payload=f.PAYLOADS["goal.decided"])),
    "object_unknown_type": (f.event("model.call"),
                            lambda e: e["objects"].append({"object_type": "person", "object_id": "p-1"})),
    "object_id_with_spaces": (f.event("model.call"),
                              lambda e: e["objects"].append({"object_type": "goal", "object_id": "my big goal"})),
}
for name, (base, fn) in event_invalid.items():
    put("SupervisorEvent", "invalid", name, mutate(base, fn))

cases = {
    "EvidenceRef": (f.evidence(), {
        "unknown_source_type": lambda d: d.update(source_type="model_said_so"),
        "locator_with_spaces": lambda d: d.update(locator="the third paragraph"),
    }),
    "Reflection": (f.reflection(), {
        "no_evidence": lambda d: d.update(evidence=[]),
        "unknown_epistemic_status": lambda d: d["observations"][0].update(epistemic_status="certain"),
        "unknown_scope": lambda d: d.update(scope="forever"),
    }),
    "Finding": (f.finding(), {
        "confidence_above_one": lambda d: d.update(confidence=1.5),
        "no_evidence": lambda d: d.update(evidence=[]),
        "unknown_status": lambda d: d.update(status="fixed"),
    }),
    "ImprovementProposal": (f.proposal(), {
        "unknown_approval_class": lambda d: d.update(approval_class="policy"),
        "no_changes": lambda d: d.update(proposed_changes=[]),
        "no_rollback_plan": lambda d: d.update(rollback_plan=""),
        "bad_change_path": lambda d: d["proposed_changes"][0].update(path="retrieval plan"),
    }),
    "ExperimentRun": (f.experiment(), {
        "real_provider": lambda d: d["reproducibility_manifest"].update(provider="anthropic"),
        "production_environment": lambda d: d.update(environment="production"),
    }),
    "ApprovalDecision": (f.approval(), {
        "agent_reviewer": lambda d: d.update(reviewer_id="supervisor"),
        "no_expiry": lambda d: d.pop("expires_at"),
        "unsigned": lambda d: d.update(signature=""),
        "unknown_authentication": lambda d: d.update(authentication_reference="clicked_ok"),
    }),
    "DeploymentRecord": (f.deployment(), {
        "deployed_by_supervisor": lambda d: d.update(deployed_by="supervisor"),
        "remote_environment": lambda d: d.update(environment="production"),
    }),
    "AuditEvent": (f.audit(), {
        "missing_entry_hash": lambda d: d.pop("entry_hash"),
        "unknown_outcome": lambda d: d.update(outcome="maybe"),
    }),
    "SupervisorMemoryRecord": (f.memory_record(), {
        "unknown_memory_type": lambda d: d.update(memory_type="product"),
        "product_domain": lambda d: d.update(domain="product_runtime"),
        "summary_too_long": lambda d: d.update(summary="x" * 2001),
    }),
    "BehaviourBundle": (f.bundle(), {
        "unknown_tier_in_plan": lambda d: d["retrieval_plan"]["family_tiers"].update(chat=["working"]),
        "no_fast_tier": lambda d: d["tiers"].update(fast=[]),
        "unknown_supervision_level": lambda d: d["supervision_defaults"].update(chat="always"),
        "extra_privacy_field": lambda d: d.update(include_sensitive_by_default=True),
    }),
}
for schema, (base, invalid) in cases.items():
    put(schema, "valid", "example", base)
    for name, fn in invalid.items():
        put(schema, "invalid", name, mutate(base, fn))

# Extra valid variants.
put("ImprovementProposal", "valid", "repo_proposal",
    f.proposal(approval_class="repo", proposal_type="prompt_update", candidate_bundle_version=None, status="proposed"))
put("DeploymentRecord", "valid", "guardrail_rollback",
    f.deployment(action="rollback", trigger="guardrail", previous_version=f.BUNDLE_B, deployed_version=f.BUNDLE_A,
                 health_status="rolled_back", rollback_status="completed"))
put("SupervisorMemoryRecord", "valid", "normative_policy",
    f.memory_record(memory_type="normative", epistemic_status="decision", evidence=[],
                    source_record={"record_type": "policy", "record_id": "policy-v1"}))
put("SupervisorMemoryRecord", "valid", "hypothesis_with_expiry",
    f.memory_record(memory_type="hypothesis", epistemic_status="hypothesis", expires_at=f.T2))

# Protocol envelopes.
proto = {
    "valid": {
        "hello_request": {"protocol_version": 1, "id": "h1", "method": "supervisor.hello", "params": {
            "protocol_version": 1, "host_version": "0.9.0", "workspace_id": f.WS, "mode": "reflect",
            "policy_sha256": "9" * 64, "store_key_b64": "A" * 43 + "=", "approval_public_key_b64": "B" * 43 + "="}},
        "ingest_request": {"protocol_version": 1, "id": "i1", "method": "supervisor.ingest",
                           "params": {"events": [f.event("model.call")]}},
        "ingest_reply": {"protocol_version": 1, "id": "i2", "in_reply_to": "i1",
                         "result": {"accepted": 1, "duplicates": 0, "dead_lettered": 0}},
        "model_generate_request": {"protocol_version": 1, "id": "g1", "method": "host.model.generate", "params": {
            "profile": "supervise.reflect", "evidence": {"events": 3}, "response_schema": {"type": "object"}}},
        "error_reply": {"protocol_version": 1, "id": "x2", "in_reply_to": "x1",
                        "error": {"code": "budget_exhausted", "message": "Daily supervise budget used.",
                                  "retryable": True}},
    },
    "invalid": {
        "unknown_method": {"protocol_version": 1, "id": "p1", "method": "supervisor.promote", "params": {}},
        "wrong_version": {"protocol_version": 2, "id": "h1", "method": "supervisor.status", "params": {}},
        "unknown_error_code": {"protocol_version": 1, "id": "x2", "in_reply_to": "x1",
                               "error": {"code": "oops", "message": "m", "retryable": False}},
        "extra_top_level": {"protocol_version": 1, "id": "s1", "method": "supervisor.status", "params": {},
                            "approve": True},
    },
}
for kind, items in proto.items():
    for name, data in items.items():
        put("SupervisorProtocol", kind, name, data)
sys.stdout.write(f"fixtures written: {sum(1 for _ in root.rglob('*.json'))}\n")
