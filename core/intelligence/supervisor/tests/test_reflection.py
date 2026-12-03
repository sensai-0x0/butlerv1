"""S5: evidence selection, deterministic checks, grounding, the reflector, triggers, and the bidirectional server."""

from __future__ import annotations

import base64
import io
import json
import os
import struct
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest

import factories as f
from butler_supervisor.api.framing import read_frame
from butler_supervisor.api.server import SupervisorServer
from butler_supervisor.application.detectors import run_checks
from butler_supervisor.application.evidence import EvidenceBundle, event_evidence_id, session_events
from butler_supervisor.application.grounding import OUTPUT_SCHEMA, ground
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.reflect import HostCallError, Reflector
from butler_supervisor.application.triggers import due_sessions
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.primitives import EpistemicStatus, sha256_hex
from butler_supervisor.domain.reflections import Finding, Reflection
from butler_supervisor.storage.clock import to_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.events import EventStore
from butler_supervisor.storage.records import RecordStore

BASE = datetime(2026, 12, 3, 1, 0, tzinfo=UTC)
POLICY = SupervisorPolicy()


class Clock:
    def __init__(self, at: datetime) -> None:
        self.now = to_us(at)

    def __call__(self) -> int:
        self.now += 1_000
        return self.now

    def advance(self, minutes: int) -> None:
        self.now += minutes * 60_000_000


def ev(n: int, event_type: str, session: str = "sess-a", turn: str | None = None, minute: int = 0,
       **payload: Any) -> dict[str, Any]:
    body = f.PAYLOADS[event_type] | payload
    objects = ([{"object_type": "session", "object_id": session}] if session else []) + (
        [{"object_type": "turn", "object_id": turn}] if turn else [])
    at = (BASE + timedelta(minutes=minute, seconds=n)).isoformat().replace("+00:00", "Z")
    return f.envelope(event_type, body, event_id=f"evt-{session or 'none'}-{n}", occurred_at=at, recorded_at=at,
                      objects=objects, correlation_id=turn or "corr-x")


def failing_session(session: str = "sess-a", minute: int = 0) -> list[dict[str, Any]]:
    uncited = {"memory_tiers_returned": {"semantic": 2, "procedural": 1}, "memory_tiers_cited": [],
               "citation_coverage": "none"}
    return [
        ev(1, "model.call", session, "turn-1", minute),
        ev(2, "turn.reflection", session, "turn-1", minute, **uncited),
        ev(3, "model.call", session, "turn-2", minute),
        ev(4, "turn.reflection", session, "turn-2", minute, **uncited),
        ev(5, "user.correction", session, None, minute, kind="retry"),
        ev(6, "user.correction", session, None, minute, kind="larger_model"),
        ev(7, "memory.search", None, "turn-1", minute),  # a host call joined to the session's turn
    ]


def scripted(output: dict[str, Any] | None = None, fail: bool = False) -> Any:
    calls: list[dict[str, Any]] = []

    def call(method: str, params: dict[str, Any]) -> dict[str, Any]:
        calls.append({"method": method, **params})
        if fail:
            raise HostCallError("timeout")
        return {"output": output or {}, "model": "claude-sonnet-5-5", "model_tier": "standard",
                "input_tokens": 1, "output_tokens": 1}

    call.calls = calls  # type: ignore[attr-defined]
    return call


@pytest.fixture
def seeded(store: Store) -> Store:
    EventStore(store).ingest([*failing_session(), ev(1, "model.call", "sess-b", "turn-b")])
    return store


def test_session_events_follow_joined_host_calls(seeded: Store) -> None:
    events = session_events(seeded, "sess-a")
    assert [e.event_type for e in events][-1] == "memory.search" or "memory.search" in {e.event_type for e in events}
    assert len(events) == 7 and all("sess-b" not in e.event_id for e in events)
    assert events == sorted(events, key=lambda e: e.occurred_at)


def test_checks_fire_on_thresholds(seeded: Store) -> None:
    checks = {c.detector.name: c for c in run_checks("sess-a", session_events(seeded, "sess-a"))}
    assert checks["sources_not_cited"].fired and checks["procedural_unused"].fired
    assert checks["answers_retried"].fired and not checks["answers_stopped"].fired
    assert not checks["call_failures"].fired and checks["call_failures"].total == 2
    assert checks["sources_not_cited"].evidence.source_type == "deterministic_check"
    assert next(iter(checks.values())).fired  # fired first


def test_grounding_relabels_untrusted_claims() -> None:
    known = {"ev-1", "ck-1"}
    output = {
        "observations": [{"text": "cited", "epistemic_status": "observed", "evidence_ids": ["ev-1", "ev-404"]},
                         {"text": "uncited", "epistemic_status": "inferred", "evidence_ids": []},
                         {"text": "model says verified", "epistemic_status": "verified", "evidence_ids": ["ck-1"]},
                         {"text": "   ", "epistemic_status": "observed", "evidence_ids": []}, "junk"],
        "failures": [{"text": "a decision", "epistemic_status": "decision", "evidence_ids": ["ev-1"]}],
        "candidate_lessons": [{"text": "lesson", "epistemic_status": "observed", "evidence_ids": ["ev-1"]}],
        "outcomes": "not a list",
    }
    grounded = ground(output, known)
    obs = grounded.claims["observations"]
    assert [(c.text, c.epistemic_status) for c in obs] == [
        ("cited", EpistemicStatus.OBSERVED), ("uncited", EpistemicStatus.HYPOTHESIS),
        ("model says verified", EpistemicStatus.OBSERVED)]
    assert obs[0].evidence_ids == ("ev-1",) and grounded.dropped_citations == 1
    assert grounded.claims["failures"][0].epistemic_status is EpistemicStatus.HYPOTHESIS
    assert grounded.claims["candidate_lessons"][0].epistemic_status is EpistemicStatus.HYPOTHESIS
    assert grounded.claims["outcomes"] == () and grounded.downgraded == 4
    assert ground(None, known).claims["observations"] == ()
    assert set(OUTPUT_SCHEMA["required"]) == set(grounded.claims)


def test_reflection_end_to_end_and_findings_substantiate(seeded: Store) -> None:
    clock = Clock(BASE + timedelta(hours=1))
    ev1 = event_evidence_id("evt-sess-a-1")
    host = scripted({"observations": [{"text": "Two answers ignored returned memory.", "epistemic_status": "observed",
                                       "evidence_ids": [ev1]}],
                     "failures": [], "outcomes": [], "corrections": [], "uncertainties": [],
                     "candidate_lessons": [{"text": "Cite procedures.", "epistemic_status": "inferred",
                                            "evidence_ids": [ev1]}]})
    first = Reflector(seeded, POLICY, "reflect", host, clock).reflect("sess-a")
    assert first.result.reflection_id and first.reflection is not None
    request = host.calls[0]
    assert request["method"] == "host.model.generate" and request["profile"] == "supervise.reflect"
    assert {e["evidence_id"] for e in request["evidence"]["events"]} >= {ev1}
    assert "sess-b" not in json.dumps(request["evidence"])
    reflection = RecordStore(seeded).latest(Reflection, first.result.reflection_id)
    assert reflection is not None and reflection.generator_version == "supervise-v1"
    assert reflection.observations[0].epistemic_status is EpistemicStatus.OBSERVED  # a fired check, cited to itself
    assert reflection.candidate_lessons[0].epistemic_status is EpistemicStatus.HYPOTHESIS
    assert {f.status for f in first.findings} == {"identified"} and len(first.findings) == 3
    memory = RecordStore(seeded).latest(SupervisorMemoryRecord, "mem-" + first.result.reflection_id)
    assert memory is not None and memory.memory_type.value == "episodic"

    EventStore(seeded).ingest(failing_session("sess-c", minute=30))
    clock.advance(60)
    second = Reflector(seeded, POLICY, "reflect", scripted({}), clock).reflect("sess-c")
    statuses = {f.finding_id: f.status for f in second.findings}
    assert set(statuses.values()) == {"substantiated"} and set(statuses) == {f.finding_id for f in first.findings}
    finding = RecordStore(seeded).history(Finding, next(iter(statuses)))
    assert [r.status for r in finding] == ["identified", "substantiated"]
    assert finding[-1].supporting_reflections == (first.result.reflection_id, second.result.reflection_id)
    assert second.result.reflection_id != first.result.reflection_id
    assert Reflector(seeded, POLICY, "reflect", scripted({}), clock).reflect("sess-c").findings == ()  # interval


def test_deferrals_and_model_failure(seeded: Store) -> None:
    clock = Clock(BASE + timedelta(hours=1))
    assert Reflector(seeded, POLICY, "observe", scripted(), clock).reflect("sess-a").result.deferred_reason == "mode"
    assert Reflector(seeded, POLICY, "reflect", scripted(), clock).reflect("sess-zz").result.deferred_reason \
        == "no_events"
    failing = Reflector(seeded, POLICY, "reflect", scripted(fail=True), clock).reflect("sess-a")
    assert failing.reflection is not None and failing.reflection.generator_version == "deterministic-v1"
    assert failing.grounding is None and failing.findings
    assert Reflector(seeded, POLICY, "reflect", scripted(), clock).reflect("sess-a").result.deferred_reason \
        == "interval"
    clock.advance(31)
    assert Reflector(seeded, POLICY, "reflect", scripted(), clock).reflect("sess-a").result.deferred_reason \
        == "no_events"  # nothing new since the last reflection
    tight = SupervisorPolicy(supervise_calls_per_day=1)
    EventStore(seeded).ingest([ev(1, "model.call", "sess-d", "turn-d", minute=50)])
    assert Reflector(seeded, tight, "reflect", scripted(), clock).reflect("sess-d").result.deferred_reason \
        == "budget"  # the failed call above spent today's single call
    assert Reflector(seeded, tight, "reflect", None, clock).calls_today() == 1


def test_bundle_stays_within_the_reflection_contract(seeded: Store) -> None:
    events = tuple(session_events(seeded, "sess-a")) * 20
    bundle = EvidenceBundle("sess-a", events, tuple({"check": i} for i in range(20)))
    assert len(bundle.events) == 56 and len(bundle.checks) == 8
    assert len(bundle.evidence()) <= 64


def test_ingest_reports_sessions_due(store: Store) -> None:
    clock = Clock(BASE + timedelta(hours=1))
    batch = failing_session()
    EventStore(store).ingest(batch)
    assert due_sessions(store, batch, POLICY, "reflect", clock) == ("sess-a",)
    assert due_sessions(store, batch, POLICY, "observe", clock) == ()
    assert due_sessions(store, [ev(9, "goal.decided", "sess-q")], POLICY, "reflect", clock) == ()
    Reflector(store, POLICY, "reflect", None, clock).reflect("sess-a")
    assert due_sessions(store, batch, POLICY, "reflect", clock) == ()  # just reflected


# --- the server, bidirectional --------------------------------------------------------------------------------

def frame(payload: dict[str, Any]) -> bytes:
    body = json.dumps(payload).encode()
    return struct.pack("<I", len(body)) + body


def req(rid: str, method: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
    return {"protocol_version": 1, "id": rid, "method": method, "params": params or {}}


def test_server_reflects_through_a_host_model_call(store_dir: Path) -> None:
    key = base64.b64encode(os.urandom(32)).decode()
    hello = req("h", "supervisor.hello", {"protocol_version": 1, "host_version": "t", "workspace_id": f.WS,
                                          "mode": "reflect", "policy_sha256": "0" * 64, "store_key_b64": key,
                                          "approval_public_key_b64": base64.b64encode(b"\x02" * 32).decode()})
    host_reply = {"protocol_version": 1, "id": "b-9", "in_reply_to": "h-1", "result": {
        "output": {name: [] for name in OUTPUT_SCHEMA["required"]}, "model": "claude-sonnet-5-5",
        "model_tier": "standard", "input_tokens": 10, "output_tokens": 5}}
    inbound = b"".join([
        frame(hello), frame(req("i", "supervisor.ingest", {"events": failing_session()})),
        frame(req("r", "supervisor.reflect", {"scope": "session", "scope_id": "sess-a"})),
        frame(req("s", "supervisor.status")),  # answered while the reflection waits for the model
        frame(req("r2", "supervisor.reflect", {"scope": "session", "scope_id": "sess-a"})),  # conflict
        frame(host_reply), frame(req("s2", "supervisor.status")), frame(req("q", "supervisor.shutdown"))])
    clock = Clock(BASE + timedelta(hours=1))
    writer = io.BytesIO()
    assert SupervisorServer(store_dir, clock=clock).serve(io.BytesIO(inbound), writer) == 0
    writer.seek(0)
    frames = [json.loads(b) for b in iter(lambda: read_frame(writer), None)]
    by = {fr.get("in_reply_to") or fr["id"]: fr for fr in frames}
    assert by["i"]["result"]["reflect_due"] == ["sess-a"]
    assert by["h-1"]["method"] == "host.model.generate" and by["h-1"]["params"]["profile"] == "supervise.reflect"
    assert [fr.get("in_reply_to") or fr["id"] for fr in frames].index("h-1") < \
        [fr.get("in_reply_to") for fr in frames].index("s")
    assert by["r2"]["error"]["code"] == "conflict"
    assert by["r"]["result"]["reflection_id"].startswith("rfl-")
    assert by["s2"]["result"]["open_findings"] == 3 and by["s2"]["result"]["supervise_calls_today"] == 1
    assert sha256_hex(by["h-1"]["params"]["response_schema"]) == sha256_hex(OUTPUT_SCHEMA)


def test_requests_that_could_call_the_host_wait_while_a_host_call_is_open(store_dir: Path) -> None:
    """While the reflection waits on the model, a prune or a re-hello is refused (retryable), so no nested host call
    can swallow the outer call's reply; ingest is still served, and the reflection completes."""
    key = base64.b64encode(os.urandom(32)).decode()
    params = {"protocol_version": 1, "host_version": "t", "workspace_id": f.WS, "mode": "reflect",
              "policy_sha256": "0" * 64, "store_key_b64": key,
              "approval_public_key_b64": base64.b64encode(b"\x02" * 32).decode()}
    host_reply = {"protocol_version": 1, "id": "b-9", "in_reply_to": "h-1", "result": {
        "output": {name: [] for name in OUTPUT_SCHEMA["required"]}, "model": "claude-sonnet-5-5",
        "model_tier": "standard", "input_tokens": 10, "output_tokens": 5}}
    inbound = b"".join([
        frame(req("h", "supervisor.hello", params)),
        frame(req("i", "supervisor.ingest", {"events": failing_session()})),
        frame(req("r", "supervisor.reflect", {"scope": "session", "scope_id": "sess-a"})),
        frame(req("m", "supervisor.maintain", {})), frame(req("h2", "supervisor.hello", params)),
        frame(req("i2", "supervisor.ingest", {"events": [ev(9, "model.call", "sess-z", "turn-z")]})),
        frame(host_reply), frame(req("m2", "supervisor.maintain", {}))])
    writer = io.BytesIO()
    SupervisorServer(store_dir, clock=Clock(BASE + timedelta(hours=1))).serve(io.BytesIO(inbound), writer)
    writer.seek(0)
    frames = [json.loads(b) for b in iter(lambda: read_frame(writer), None)]
    by = {fr.get("in_reply_to") or fr["id"]: fr for fr in frames}
    for refused in ("m", "h2"):
        assert by[refused]["error"]["code"] == "conflict" and by[refused]["error"]["retryable"] is True
    assert by["i2"]["result"]["accepted"] == 1
    assert by["r"]["result"]["reflection_id"].startswith("rfl-")
    assert "result" in by["m2"]  # once the host call is answered, a prune runs
