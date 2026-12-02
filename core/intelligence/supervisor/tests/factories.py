"""Valid example records with correct hashes, shared by tests and the committed fixtures."""

from __future__ import annotations

import base64
import copy
from typing import Any

from butler_supervisor.domain.governance import audit_entry_hash
from butler_supervisor.domain.primitives import sha256_hex
from butler_supervisor.domain.proposals import ChangeOp, diff_hash

T0 = "2026-12-03T01:00:00Z"
T1 = "2026-12-03T01:05:00Z"
T2 = "2026-12-04T01:05:00Z"
WS = "ws-local"
BUNDLE_A = "a" * 64
BUNDLE_B = "b" * 64
DATASET = "d" * 64
SIG = base64.b64encode(b"\x01" * 64).decode()
KEY_ID = "e" * 64


def envelope(event_type: str, payload: dict[str, Any], **overrides: Any) -> dict[str, Any]:
    event = {
        "event_id": f"evt-{event_type.replace('.', '-')}-1", "schema_version": "1", "event_type": event_type,
        "occurred_at": T0, "recorded_at": T1, "actor_type": "butler_app", "actor_id": "butler-app",
        "domain": "product_runtime", "workspace_id": WS, "correlation_id": "corr-1", "sensitivity": "internal",
        "objects": [{"object_type": "session", "object_id": "sess-1"}, {"object_type": "turn", "object_id": "turn-1"}],
        "payload": payload, "payload_hash": sha256_hex(payload),
    }
    return event | overrides


PAYLOADS: dict[str, dict[str, Any]] = {
    "model.call": {"method": "stream", "profile": "chat.default", "provider": "anthropic", "model": "claude-haiku-5-5",
                   "model_tier": "fast", "prompt_version": "chat-v1", "bundle_version": BUNDLE_A, "tool_rounds": 0,
                   "source_count": 2, "context_ref_count": 0, "input_tokens": 420, "output_tokens": 96,
                   "cost_micros_usd": 90, "latency_ms": 1800, "first_event_ms": 410, "outcome": "ok"},
    "turn.reflection": {"profile": "chat.default", "model_tier": "fast", "prompt_version": "chat-v1",
                        "bundle_version": BUNDLE_A, "memory_tiers_queried": ["semantic", "episodic"],
                        "memory_tiers_returned": {"semantic": 2, "episodic": 0}, "memory_tiers_cited": ["semantic"],
                        "confidence": "medium", "missing": ["procedure"], "citation_coverage": "partial",
                        "card_status": "ok", "lesson_outcome": "none"},
    "user.correction": {"kind": "larger_model", "profile": "chat.default", "model_tier": "fast"},
    "lesson.decided": {"decision": "approved", "kind": "decision", "text_length": 42},
    "goal.decided": {"decision": "approved", "step_count": 4},
    "memory.search": {"origin": "context", "tiers_requested": ["semantic"], "returned": {"semantic": 3},
                      "sensitive_dropped": 1},
    "tool.proposal": {"tool": "goals.create", "status": "awaiting_approval"},
    "eval.run": {"suite": "routing", "provider": "fake", "score_bp": 10000, "cases": 19, "passed": True,
                 "dataset_version": DATASET},
    "approval.decided": {"proposal_id": "prop-1", "proposal_version": 1, "decision": "approved",
                         "approval_class": "bundle.low"},
    "deployment.recorded": {"deployment_id": "dep-1", "proposal_id": "prop-1", "action": "promote",
                            "trigger": "approval", "bundle_version": BUNDLE_B, "previous_bundle_version": BUNDLE_A},
}


def event(event_type: str = "model.call", **overrides: Any) -> dict[str, Any]:
    """A fresh copy every call: tests may mutate it without leaking into the shared PAYLOADS."""
    return envelope(event_type, copy.deepcopy(PAYLOADS[event_type]), **overrides)


def evidence(evidence_id: str = "ev-1", source_type: str = "event", source_id: str = "evt-model-call-1") -> dict:
    return {"evidence_id": evidence_id, "source_type": source_type, "source_id": source_id, "observed_at": T0,
            "sensitivity": "internal"}


def reflection() -> dict[str, Any]:
    return {
        "reflection_id": "refl-1", "scope": "session", "scope_id": "sess-1", "workspace_id": WS, "created_at": T1,
        "generator_version": "supervise-reflect-v1", "inspected_versions": {"bundle": BUNDLE_A[:12]},
        "evidence": [evidence(), evidence("ev-2", "eval_run", "eval-routing-1")],
        "observations": [{"text": "Two procedural questions were answered without procedural memory.",
                          "epistemic_status": "observed", "evidence_ids": ["ev-1"]}],
        "failures": [{"text": "Routing suite still passes, so the gap is retrieval, not routing.",
                      "epistemic_status": "verified", "evidence_ids": ["ev-2"]}],
        "uncertainties": [{"text": "Routines may simply be missing for these topics.",
                           "epistemic_status": "hypothesis"}],
        "status": "draft",
    }


def finding() -> dict[str, Any]:
    return {
        "finding_id": "find-1", "workspace_id": WS, "category": "retrieval",
        "title": "Procedural questions miss procedural memory",
        "description": "Procedural questions retrieved only semantic memory and cited no routines.",
        "signature": "c" * 64, "epistemic_status": "inferred", "confidence": 0.7,
        "confidence_rationale": "Seen in 6 of 9 procedural turns over 3 days.",
        "evidence": [evidence()], "supporting_reflections": ["refl-1"],
        "affected_components": ["retrieval_plan"], "inspected_versions": {"bundle": BUNDLE_A[:12]},
        "first_observed_at": T0, "last_observed_at": T1, "status": "substantiated",
    }


CHANGES = [{"op": "replace", "path": "/retrieval_plan/family_tiers/chat", "value": ["procedural", "semantic"]}]


def proposal(**overrides: Any) -> dict[str, Any]:
    changes = overrides.pop("proposed_changes", CHANGES)
    value = {
        "proposal_id": "prop-1", "workspace_id": WS, "proposal_type": "retrieval_update",
        "approval_class": "bundle.low", "title": "Search routines first for chat",
        "problem_statement": "Procedural questions miss procedural memory.", "supporting_findings": ["find-1"],
        "supporting_evidence": [evidence()], "affected_components": ["retrieval_plan"],
        "baseline_versions": {"bundle": BUNDLE_A[:12]}, "proposed_changes": changes,
        "proposed_diff_hash": diff_hash(tuple(ChangeOp.model_validate(c) for c in changes)),
        "candidate_bundle_version": BUNDLE_B, "expected_benefits": ["More procedural answers cite routines"],
        "expected_risks": ["Slightly fewer semantic items for chat"], "confidence": 0.6,
        "priority": {"impact": 0.6, "confidence": 0.6, "risk": 0.2, "effort": 0.1, "reversibility": 1.0,
                     "alignment": 0.8},
        "impact": "medium", "implementation_complexity": "low", "evaluation_plan_id": "plan-context-1",
        "rollback_plan": "Restore the previous bundle; guardrails trigger it automatically.",
        "status": "awaiting_approval", "proposer_id": "supervisor", "created_at": T0, "updated_at": T1, "version": 1,
    }
    return value | overrides


def experiment() -> dict[str, Any]:
    return {
        "experiment_id": "exp-1", "proposal_id": "prop-1", "proposal_version": 1,
        "diff_hash": proposal()["proposed_diff_hash"], "environment": "fixture_fake", "started_at": T0,
        "completed_at": T1, "baseline_metrics": {"context.procedural_cited": 0.2},
        "candidate_metrics": {"context.procedural_cited": 0.8}, "regressions": [], "failure_examples": [],
        "reproducibility_manifest": {"runtime_version": "0.1.0", "supervisor_version": "0.1.0",
                                     "dataset_version": DATASET, "evaluator_version": "evals-1",
                                     "provider": "fake", "seed": 7, "baseline_bundle_version": BUNDLE_A,
                                     "candidate_bundle_version": BUNDLE_B, "cases": 24},
        "result": "passed",
    }


def approval(**overrides: Any) -> dict[str, Any]:
    return {
        "approval_id": "appr-1", "proposal_id": "prop-1", "proposal_version": 1, "approval_class": "bundle.low",
        "diff_hash": proposal()["proposed_diff_hash"], "reviewer_id": "person:local", "reviewer_role": "owner",
        "decision": "approved", "rationale": "", "decided_at": T1, "expires_at": T2,
        "authentication_reference": "local_authentication:biometry", "signing_key_id": KEY_ID, "signature": SIG,
    } | overrides


def deployment(**overrides: Any) -> dict[str, Any]:
    return {
        "deployment_id": "dep-1", "workspace_id": WS, "proposal_id": "prop-1", "proposal_version": 1,
        "approval_id": "appr-1", "approved_diff_hash": proposal()["proposed_diff_hash"], "action": "promote",
        "trigger": "approval", "environment": "local", "previous_version": BUNDLE_A, "deployed_version": BUNDLE_B,
        "deployed_by": "butler_app", "deployed_at": T1, "health_status": "pending", "rollback_target": BUNDLE_A,
    } | overrides


def audit(sequence: int = 1, prev_hash: str | None = None) -> dict[str, Any]:
    entry = {
        "audit_id": f"aud-{sequence}", "workspace_id": WS, "sequence": sequence, "occurred_at": T1,
        "actor_id": "supervisor", "actor_type": "supervisor", "action": "proposal.created", "target_type": "proposal",
        "target_id": "prop-1", "reason": "", "correlation_id": "corr-1", "outcome": "success",
        "before_hash": None, "after_hash": "f" * 64, "prev_hash": prev_hash,
    }
    return entry | {"entry_hash": audit_entry_hash(entry)}


def memory_record(**overrides: Any) -> dict[str, Any]:
    return {
        "memory_id": "mem-1", "workspace_id": WS, "domain": "supervisor", "memory_type": "semantic",
        "epistemic_status": "inferred", "title": "Procedural questions miss procedural memory",
        "summary": "Substantiated finding find-1; candidate fix prop-1.", "confidence": 0.7,
        "confidence_rationale": "Seen in 6 of 9 procedural turns.", "evidence": [evidence()],
        "source_record": {"record_type": "finding", "record_id": "find-1"},
        "inspected_versions": {"bundle": BUNDLE_A[:12]}, "created_at": T1,
    } | overrides


def bundle() -> dict[str, Any]:
    return {
        "bundle_schema_version": 1,
        "profiles": {"chat.default": {"max_output_tokens": 16000}, "summarize.fast": {"max_output_tokens": 2000,
                                                                                      "tier": "fast"}},
        "tiers": {"fast": [{"provider": "anthropic", "model": "claude-haiku-5-5", "effort": "low"}],
                  "standard": [{"provider": "anthropic", "model": "claude-opus-5-5", "effort": "medium"}],
                  "deep": [{"provider": "anthropic", "model": "claude-opus-5-5", "effort": "high"}]},
        "retrieval_plan": {"family_tiers": {"chat": ["semantic", "episodic"], "plan": ["procedural", "semantic"]},
                           "procedural_cues": True, "episodic_cues": True, "per_tier_quota": 3},
        "prompt_versions": {"chat": "chat-v1", "reflect": "reflect-v1"},
        "supervision_defaults": {"chat": "card", "summarize": "reflect"},
        "guardrails": [{"metric": "error_rate", "comparator": "max_increase_abs", "threshold": 0.02,
                        "window_turns": 50}],
    }
