"""Storage v2 (migration 0002): lifecycle on memory revisions, typed memory links, append-only loop runs."""

from __future__ import annotations

import pytest
from pydantic import ValidationError
from sqlalchemy import text
from sqlalchemy.exc import DatabaseError, IntegrityError

import factories as f
from butler_supervisor.domain.lifecycle import MemoryLifecycle
from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType, link_id
from butler_supervisor.domain.loops import MemoryLoop
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.storage import migrator
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.loop_runs import LoopRunRecord, LoopRuns
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.memory_search import search
from butler_supervisor.storage.records import RecordStore

L = MemoryLifecycle


def _hypothesis(memory_id: str = "mem-h", **overrides: object) -> SupervisorMemoryRecord:
    return SupervisorMemoryRecord.model_validate(f.memory_record(
        memory_id=memory_id, memory_type="hypothesis", epistemic_status="hypothesis",
        title="Procedural questions may miss procedural memory", expires_at=f.T2, **overrides))


def test_store_is_at_revision_0002_with_the_new_tables(store: Store) -> None:
    assert migrator.current(store.engine) == migrator.head(store.engine)  # 0002 and later
    with store.engine.connect() as connection:
        names = {r[0] for r in connection.execute(text("SELECT name FROM sqlite_master WHERE type = 'table'"))}
        columns = {r[1] for r in connection.execute(text("PRAGMA table_info(supervisor_memory)"))}
    assert {"loop_runs", "memory_links", "memory_link_pairs"} <= names
    assert "lifecycle" in columns


def test_lifecycle_is_part_of_the_record_and_validated() -> None:
    assert _hypothesis().effective_lifecycle is L.OPEN
    assert SupervisorMemoryRecord.model_validate(f.memory_record()).effective_lifecycle is L.ACTIVE
    with pytest.raises(ValidationError, match="lifecycle"):
        SupervisorMemoryRecord.model_validate(f.memory_record(lifecycle="supported"))  # semantic rows aren't hypotheses


def test_revisions_carry_the_lifecycle_column(store: Store, clock) -> None:
    records = RecordStore(store, clock)
    records.save(_hypothesis())
    records.save(_hypothesis(lifecycle="supported"))
    with store.engine.connect() as connection:
        rows = connection.execute(text(
            "SELECT revision, lifecycle FROM supervisor_memory WHERE memory_id = 'mem-h' ORDER BY revision")).all()
    assert [tuple(r) for r in rows] == [(1, "open"), (2, "supported")]


def test_search_excludes_refuted_rejected_and_expired_lifecycles(store: Store, clock) -> None:
    records = RecordStore(store, clock)
    records.save(_hypothesis("mem-open"))
    records.save(_hypothesis("mem-refuted"))
    records.save(_hypothesis("mem-refuted", lifecycle="refuted"))
    records.save(_hypothesis("mem-expired", lifecycle="expired"))
    hits = {h.memory_id for h in search(store, "procedural memory", clock=lambda: 0)}
    assert hits == {"mem-open"}


def test_links_are_typed_idempotent_and_append_only(store: Store, clock) -> None:
    links = MemoryLinks(store, clock)
    link = MemoryLink(relation=LinkRelation.DERIVED_FROM, source_type=NodeType.MEMORY, source_id="mem-h",
                      target_type=NodeType.FINDING, target_id="find-1")
    assert links.add(link) is True and links.add(link) is False  # same id: recorded once
    assert link.link_id == link_id(LinkRelation.DERIVED_FROM, NodeType.MEMORY, "mem-h", NodeType.FINDING, "find-1")
    assert [x.target_id for x in links.from_node(NodeType.MEMORY, "mem-h")] == ["find-1"]
    with pytest.raises(ValueError, match="cannot link"):
        MemoryLink(relation=LinkRelation.SUPERSEDES, source_type=NodeType.FINDING, source_id="find-1",
                   target_type=NodeType.MEMORY, target_id="mem-h")
    with store.engine.begin() as connection, pytest.raises((IntegrityError, DatabaseError), match="cannot link"):
        connection.execute(text(
            "INSERT INTO memory_links (link_id, workspace_id, relation, source_type, source_id, target_type,"
            " target_id, created_at_us) VALUES ('x', 'ws-local', 'supersedes', 'finding', 'f', 'memory', 'm', 1)"))
    with store.engine.begin() as connection, pytest.raises(DatabaseError, match="append-only"):
        connection.execute(text("UPDATE memory_links SET target_id = 'other'"))


def test_loop_runs_are_permanent_and_give_last_runs(store: Store, clock) -> None:
    runs = LoopRuns(store, clock)
    runs.add(LoopRunRecord(loop=MemoryLoop.FAST, status="completed", reason="runs every prune", started_at_us=10,
                           finished_at_us=20, counts={"hypotheses": 2}, next_due_us=None))
    runs.add(LoopRunRecord(loop=MemoryLoop.PHASE, status="skipped", reason="period not passed", started_at_us=30,
                           finished_at_us=30, counts={}, next_due_us=99))
    assert runs.last_completed() == {MemoryLoop.FAST: 10}  # skipped runs never count as a run
    assert [r.loop for r in runs.recent()] == [MemoryLoop.PHASE, MemoryLoop.FAST]
    with store.engine.begin() as connection, pytest.raises(DatabaseError, match="permanent"):
        connection.execute(text("DELETE FROM loop_runs"))


def test_database_link_pairs_match_the_domain(store: Store) -> None:
    from butler_supervisor.domain.links import ALLOWED_PAIRS

    with store.engine.connect() as connection:
        rows = connection.execute(text("SELECT relation, source_type, target_type FROM memory_link_pairs")).all()
    assert {tuple(r) for r in rows} == {(r.value, s.value, t.value) for r, s, t in ALLOWED_PAIRS}


def test_rows_from_before_v2_keep_their_default_lifecycle(tmp_path) -> None:
    from types import SimpleNamespace

    from butler_supervisor.storage.database import make_engine

    engine = make_engine(tmp_path / "old.sqlite")
    migrator.upgrade(engine, "0001")
    with engine.begin() as connection:
        connection.execute(text(
            "INSERT INTO supervisor_memory (memory_id, revision, workspace_id, created_at_us, memory_type,"
            " epistemic_status, title, summary, confidence, source_record_type, source_record_id, record_hash,"
            " record_sealed) VALUES ('mem-old', 1, 'ws', 1, 'semantic', 'inferred', 'Procedural memory gap',"
            " 'old row', 0.5, 'finding', 'find-1', :h, x'00')"), {"h": "a" * 64})
    migrator.upgrade(engine)
    with engine.connect() as connection:
        assert connection.execute(text("SELECT lifecycle FROM supervisor_memory")).scalar() is None
    hits = search(SimpleNamespace(engine=engine, connect=engine.connect), "procedural memory", clock=lambda: 0)  # type: ignore[arg-type]
    assert [h.memory_id for h in hits] == ["mem-old"]
    migrator.downgrade(engine, "0001")
    with engine.connect() as connection:
        columns = {r[1] for r in connection.execute(text("PRAGMA table_info(supervisor_memory)"))}
    assert "lifecycle" not in columns
