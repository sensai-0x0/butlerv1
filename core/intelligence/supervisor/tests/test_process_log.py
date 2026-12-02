"""Ingestion and the OCEL 2.0 process log: activities, objects, qualifiers, history, relations, views, export."""

from __future__ import annotations

import copy
import sqlite3
from pathlib import Path

import pytest
from sqlalchemy import text

import factories as f
from butler_supervisor.domain.primitives import sha256_hex
from butler_supervisor.processlog import catalog_v1
from butler_supervisor.processlog.export import export_ocel
from butler_supervisor.processlog.projector import activity_for, flatten
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.events import EventStore
from conftest import SteppingClock


def _rows(store: Store, sql: str, **params: object) -> list[tuple]:
    with store.engine.connect() as connection:
        return [tuple(r) for r in connection.execute(text(sql), params).all()]


def _turn(turn: str, at: str, *events: tuple[str, dict]) -> list[dict]:
    """Events of one turn (same session), one second apart."""
    out = []
    for i, (event_type, changes) in enumerate(events):
        payload = copy.deepcopy(f.PAYLOADS[event_type]) | changes
        out.append(f.envelope(event_type, payload, event_id=f"{turn}-{i}", occurred_at=f"{at}:0{i}Z",
                              objects=[{"object_type": "session", "object_id": "sess-1"},
                                       {"object_type": "turn", "object_id": turn}]))
    return out


# --- catalog and projection ----------------------------------------------------------------------------------


def test_catalog_is_well_formed() -> None:
    maps = [a.map for a in catalog_v1.ACTIVITIES]
    assert len(maps) == len(set(maps)) and all(m.isalnum() for m in maps)
    names = [a.name for a in catalog_v1.ACTIVITIES]
    assert len(names) == len(set(names))
    assert {f.event_type for f in catalog_v1.EVENT_FAMILIES} == set(f.PAYLOADS)
    assert len({o.prefix for o in catalog_v1.OBJECT_TYPES}) == len(catalog_v1.OBJECT_TYPES)


@pytest.mark.parametrize(("event_type", "changes", "activity"), [
    ("model.call", {}, "Call Model"),
    ("model.call", {"outcome": "timeout"}, "Time Out Model Call"),
    ("user.correction", {"kind": "stop"}, "Stop Answer"),
    ("tool.proposal", {"status": "not_allowed"}, "Refuse Tool Call"),
    ("tool.proposal", {"status": "invalid_arguments"}, "Refuse Tool Call"),
    ("deployment.recorded", {"action": "rollback"}, "Roll Back Bundle"),
])
def test_outcomes_split_into_activities(event_type: str, changes: dict, activity: str) -> None:
    assert activity_for(event_type, f.PAYLOADS[event_type] | changes).name == activity


def test_flatten_spreads_tiers_and_joins_lists() -> None:
    flat = flatten("turn.reflection", f.PAYLOADS["turn.reflection"])
    assert flat["memory_tiers_queried"] == "semantic,episodic"
    assert flat["returned_semantic"] == 2 and flat["returned_episodic"] == 0
    assert flatten("eval.run", f.PAYLOADS["eval.run"])["passed"] == 1


# --- ingestion ---------------------------------------------------------------------------------------------


def test_ingest_is_idempotent_and_dead_letters_bad_input(store: Store) -> None:
    events = EventStore(store, SteppingClock())
    good = f.event("model.call")
    assert events.ingest([good]).accepted == 1
    assert events.ingest([good]).duplicates == 1
    conflict = copy.deepcopy(good)
    conflict["payload"]["latency_ms"] = 5
    conflict["payload_hash"] = sha256_hex(conflict["payload"])
    tampered = f.event("goal.decided", event_id="evt-tampered")
    tampered["payload"]["step_count"] = 9
    result = events.ingest([conflict, tampered, f.event("goal.decided", event_id="evt-x", workspace_id="ws-other"),
                            {"event_type": "model.call"}, ["not", "an", "object"]])
    assert result.dead_lettered == 5 and result.accepted == 0
    reasons = sorted(r[0] for r in _rows(store, "SELECT reason_code FROM dead_letters"))
    assert reasons == ["conflicting_duplicate", "invalid_schema", "not_an_object", "payload_hash_mismatch",
                       "wrong_workspace"]
    assert events.counts()["supervisor_events"] == 1


def test_payload_is_sealed_and_verifiable(store: Store) -> None:
    events = EventStore(store, SteppingClock())
    events.ingest([f.event("model.call")])
    assert events.payload("evt-model-call-1") == f.PAYLOADS["model.call"]
    sealed = _rows(store, "SELECT payload_sealed FROM supervisor_events")[0][0]
    assert b"claude-haiku" not in sealed  # sealed at rest, not plaintext


# --- OCEL tables ---------------------------------------------------------------------------------------------


@pytest.fixture
def mined(store: Store) -> Store:
    log = (
        _turn("turn-a", "2026-12-03T01:00", ("memory.search", {}), ("model.call", {}), ("turn.reflection", {}))
        + _turn("turn-b", "2026-12-03T02:00", ("memory.search", {}), ("model.call", {}),
                ("user.correction", {"kind": "retry"}), ("model.call", {}))
        + [f.event("approval.decided", event_id="appr-ev", occurred_at="2026-12-03T03:00:00Z", objects=[]),
           f.event("deployment.recorded", event_id="dep-ev", occurred_at="2026-12-03T03:05:00Z", objects=[])]
    )
    assert EventStore(store, SteppingClock()).ingest(log).accepted == len(log)
    return store


def test_events_land_in_their_activity_tables_with_typed_attributes(mined: Store) -> None:
    rows = _rows(mined, "SELECT ocel_id, ocel_time, latency_ms, model_tier FROM ocel_event_CallModel "
                        "ORDER BY ocel_time")
    assert [r[0] for r in rows] == ["turn-a-1", "turn-b-1", "turn-b-3"]
    assert rows[0][1] == "2026-12-03T01:00:01.000000Z" and rows[0][2] == 1800 and rows[0][3] == "fast"
    assert _rows(mined, "SELECT ocel_type FROM ocel_event WHERE ocel_id = 'turn-b-2'") == [("Retry Answer",)]


def test_objects_and_qualifiers(mined: Store) -> None:
    links = set(_rows(mined, "SELECT ocel_object_id, ocel_qualifier FROM ocel_event_object "
                             "WHERE ocel_event_id = 'turn-a-1'"))
    assert {("turn:turn-a", "for turn"), ("session:sess-1", "in session"),
            ("profile:chat.default", "uses profile"), ("model:claude-haiku-5-5", "served by"),
            ("prompt:chat-v1", "with prompt"), (f"bundle:{f.BUNDLE_A}", "under bundle")} <= links
    types = dict(_rows(mined, "SELECT ocel_type, COUNT(*) FROM ocel_object GROUP BY ocel_type"))
    assert types["Turn"] == 2 and types["Session"] == 1 and types["Bundle"] == 2


def test_object_attributes_have_history(mined: Store) -> None:
    initial = _rows(mined, "SELECT ocel_time, provider FROM ocel_object_Model WHERE ocel_id = 'model:claude-haiku-5-5'")
    assert initial == [("1970-01-01T00:00:00.000000Z", "anthropic")]
    history = _rows(mined, "SELECT ocel_changed_field, status, version FROM ocel_object_Proposal "
                           "WHERE ocel_id = 'proposal:prop-1' ORDER BY ocel_time, ocel_changed_field")
    assert (None, None, None) in history
    assert ("status", "approved", None) in history and ("status", "promoted", None) in history
    bundle = _rows(mined, f"SELECT status FROM ocel_object_Bundle WHERE ocel_id = 'bundle:{f.BUNDLE_A}' "
                          "AND ocel_changed_field = 'status'")
    assert bundle == [("superseded",)]


def test_object_relations(mined: Store) -> None:
    relations = set(_rows(mined, "SELECT ocel_source_id, ocel_target_id, ocel_qualifier FROM ocel_object_object"))
    assert ("turn:turn-a", "session:sess-1", "part of") in relations
    assert ("deployment:dep-1", "proposal:prop-1", "implements") in relations
    assert (f"bundle:{f.BUNDLE_B}", f"bundle:{f.BUNDLE_A}", "replaces") in relations


def test_flat_log_and_directly_follows_views(mined: Store) -> None:
    trace = _rows(mined, "SELECT activity FROM pm_flat_log WHERE object_type = 'Turn' AND case_id = 'turn:turn-b' "
                         "ORDER BY timestamp_us, seq")
    assert [t[0] for t in trace] == ["Search Memory", "Call Model", "Retry Answer", "Call Model"]
    dfg = {(s, t): n for s, t, n in _rows(
        mined, "SELECT source, target, frequency FROM pm_directly_follows WHERE object_type = 'Turn'")}
    assert dfg[("Search Memory", "Call Model")] == 2
    assert dfg[("Call Model", "Retry Answer")] == 1 and dfg[("Call Model", "Reflect On Turn")] == 1


def test_export_is_spec_named_ocel(mined: Store, tmp_path: Path) -> None:
    path = tmp_path / "butler.ocel.sqlite"
    counts = export_ocel(mined.engine, path)
    assert counts["event"] == 9 and counts["event_CallModel"] == 3
    with sqlite3.connect(path) as connection:
        tables = {r[0] for r in connection.execute("SELECT name FROM sqlite_master WHERE type = 'table'")}
        assert {"event", "object", "event_object", "object_object", "event_map_type", "object_map_type",
                "event_CallModel", "object_Turn"} <= tables
        assert not any(t.startswith("ocel_") for t in tables)
        mapped = dict(connection.execute("SELECT ocel_type, ocel_type_map FROM event_map_type"))
        assert mapped["Call Model"] == "CallModel"
        assert not [r for r in connection.execute("PRAGMA foreign_key_check")]
    assert path.stat().st_mode & 0o777 == 0o600
    export_ocel(mined.engine, path)  # overwrites cleanly
