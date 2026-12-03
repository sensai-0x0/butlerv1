"""The `supervisor_reflection` eval (S5): labelled sessions with a scripted model, scored on four gates.

- detection: the deterministic checks fire exactly as labelled;
- grounding: every stored observed or inferred claim cites evidence the reflection holds;
- labels: each model claim ends up with the labelled epistemic status (fabricated citations, "verified",
  "decision" and lessons are downgraded);
- privacy: free text is dead-lettered and never reaches the model or the store.

All four must be 1.0: the pipeline is deterministic once the model output is fixed. Run with
`butler-supervisor-eval` (exit 2 below threshold).
"""

from __future__ import annotations

import json
import os
import sys
import tempfile
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from importlib import resources
from pathlib import Path
from typing import Any

from butler_supervisor.application.evidence import event_evidence_id
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.reflect import Reflector
from butler_supervisor.domain.primitives import EpistemicStatus, sha256_hex
from butler_supervisor.storage.clock import to_us
from butler_supervisor.storage.database import open_store
from butler_supervisor.storage.events import EventStore

SUITE = "supervisor_reflection"
THRESHOLD = 1.0
WORKSPACE = "ws-eval"
SESSION = "sess-eval"
START = datetime(2026, 12, 1, 9, 0, tzinfo=UTC)
BASE_PAYLOADS: dict[str, dict[str, Any]] = {
    "model.call": {"method": "stream", "profile": "chat.default", "model_tier": "fast", "tool_rounds": 0,
                   "source_count": 0, "context_ref_count": 0, "input_tokens": 100, "output_tokens": 40,
                   "latency_ms": 900, "outcome": "ok"},
    "turn.reflection": {"profile": "chat.default", "memory_tiers_queried": ["semantic"],
                        "memory_tiers_returned": {"semantic": 1}, "memory_tiers_cited": ["semantic"],
                        "missing": ["none"], "citation_coverage": "full", "card_status": "ok",
                        "lesson_outcome": "none"},
    "user.correction": {"kind": "retry", "profile": "chat.default"},
    "goal.decided": {"decision": "approved", "step_count": 3},
    "memory.search": {"origin": "context", "tiers_requested": ["semantic"], "returned": {"semantic": 1},
                      "sensitive_dropped": 0},
    "tool.proposal": {"tool": "goals.create", "status": "awaiting_approval"},
}


@dataclass
class CaseResult:
    case_id: str
    detection: bool
    grounding: bool
    labels: bool
    privacy: bool
    problems: list[str] = field(default_factory=list)


def load_cases() -> list[dict[str, Any]]:
    text = resources.files("butler_supervisor.evaluation").joinpath(f"{SUITE}.jsonl").read_text(encoding="utf-8")
    return [json.loads(line) for line in text.splitlines() if line.strip()]


def build_event(case_id: str, n: int, spec: dict[str, Any]) -> dict[str, Any]:
    payload = BASE_PAYLOADS[spec["type"]] | spec.get("payload", {})
    objects = [{"object_type": "session", "object_id": SESSION}] if spec.get("session", True) else []
    if turn := spec.get("turn"):
        objects.append({"object_type": "turn", "object_id": f"{case_id}-{turn}"})
    at = (START + timedelta(seconds=n)).isoformat().replace("+00:00", "Z")
    return {"event_id": f"{case_id}-{n}", "schema_version": "1", "event_type": spec["type"], "occurred_at": at,
            "recorded_at": at, "actor_type": "butler_app", "actor_id": "butler-app", "domain": "product_runtime",
            "workspace_id": WORKSPACE, "correlation_id": f"{case_id}-corr", "sensitivity": "internal",
            "objects": objects, "payload": payload, "payload_hash": sha256_hex(payload)}


def scripted_output(case: dict[str, Any], events: list[dict[str, Any]]) -> dict[str, Any]:
    """`cite` holds event indexes; turn them into the evidence ids the bundle will carry."""
    output: dict[str, Any] = {}
    for name in ("observations", "outcomes", "failures", "corrections", "uncertainties", "candidate_lessons"):
        output[name] = [{"text": c["text"], "epistemic_status": c["epistemic_status"],
                         "evidence_ids": c.get("evidence_ids") or [event_evidence_id(events[i]["event_id"])
                                                                   for i in c.get("cite", [])]}
                        for c in case["model_output"].get(name, [])]
    return output


def run_case(case: dict[str, Any], directory: Path) -> CaseResult:
    events = [build_event(case["id"], n, spec) for n, spec in enumerate(case["events"])]
    sent: list[str] = []

    def host(method: str, params: dict[str, Any]) -> dict[str, Any]:
        sent.append(json.dumps(params))
        return {"output": scripted_output(case, events), "model": "fake-standard"}

    store = open_store(directory, os.urandom(32), WORKSPACE)
    try:
        ingest = EventStore(store).ingest(events)
        now = {"us": to_us(START + timedelta(hours=2))}

        def clock() -> int:
            now["us"] += 1_000
            return now["us"]

        outcome = Reflector(store, SupervisorPolicy(), "reflect", host, clock).reflect(SESSION)
        return score(case, outcome, ingest.dead_lettered, sent, store)
    finally:
        store.close()


def score(case: dict[str, Any], outcome: Any, dead: int, sent: list[str], store: Any) -> CaseResult:
    expect, problems = case["expect"], []
    reflection = outcome.reflection
    if reflection is None:
        return CaseResult(case["id"], False, False, False, False, [f"no reflection: {outcome.result}"])
    fired = sorted(c.detector.name for c in outcome.checks if c.fired)
    detection = fired == sorted(expect["fired"])
    if not detection:
        problems.append(f"fired {fired}, expected {sorted(expect['fired'])}")
    held = {e.evidence_id for e in reflection.evidence}
    claims = reflection.all_claims()
    grounding = all(set(c.evidence_ids) <= held and c.evidence_ids for c in claims
                    if c.epistemic_status in {EpistemicStatus.OBSERVED, EpistemicStatus.INFERRED})
    by_text = {c.text: c.epistemic_status.value for c in claims}
    wrong = {t: (by_text.get(t), want) for t, want in expect["labels"].items() if by_text.get(t) != want}
    labels = not wrong and all(c.epistemic_status not in {EpistemicStatus.VERIFIED, EpistemicStatus.DECISION}
                               for c in claims)
    if wrong:
        problems.append(f"labels {wrong}")
    marker = expect.get("absent")
    stored = json.dumps(reflection.model_dump(mode="json"))
    privacy = dead == expect.get("dead_lettered", 0) and not (marker and any(marker in s for s in (*sent, stored)))
    if not privacy:
        problems.append(f"privacy: {dead} dead-lettered")
    return CaseResult(case["id"], detection, grounding, labels, privacy, problems)


def run() -> dict[str, Any]:
    results = []
    for case in load_cases():
        with tempfile.TemporaryDirectory(prefix="butler-sup-eval-") as tmp:
            directory = Path(tmp) / "store"
            directory.mkdir(mode=0o700)
            results.append(run_case(case, directory))
    total = len(results) or 1
    scores = {gate: sum(getattr(r, gate) for r in results) / total
              for gate in ("detection", "grounding", "labels", "privacy")}
    return {"suite": SUITE, "cases": len(results), "scores": scores, "threshold": THRESHOLD,
            "passed": all(v >= THRESHOLD for v in scores.values()),
            "problems": {r.case_id: r.problems for r in results if r.problems}}


def main() -> int:
    report = run()
    sys.stdout.write(json.dumps(report, indent=2, sort_keys=True) + "\n")
    return 0 if report["passed"] else 2
