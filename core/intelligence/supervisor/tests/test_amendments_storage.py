"""Storage v3 (migration 0003): amendment records stored beside untouched originals; search reads the overlay."""

from __future__ import annotations

import pytest
from sqlalchemy import text
from sqlalchemy.exc import DatabaseError

import factories as f
from butler_supervisor.domain.amendments import MemoryAmendment
from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.storage import migrator
from butler_supervisor.storage.amendments import Amendments
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.memory_search import search
from butler_supervisor.storage.records import RecordStore

AUTHOR = {"judge_model": "claude-opus-5-5", "editor_model": "claude-sonnet-5-5", "prompt_version": "supervise-v1"}


def _amendment(status: str = "applied", **overrides: object) -> MemoryAmendment:
    return MemoryAmendment.model_validate({
        "amendment_id": "amd-1", "workspace_id": "ws-local", "memory_id": "mem-1", "base_revision": 1,
        "summary": "Search routines before facts whenever a question asks how to do something.",
        "reason": "States the fix.", "value_before": 0.4, "value_after": 0.8, "author": AUTHOR,
        "status": status, "created_at": f.T2} | overrides)


def _seed(store: Store, clock) -> RecordStore:
    records = RecordStore(store, clock)
    records.save(SupervisorMemoryRecord.model_validate(f.memory_record()))
    return records


def test_store_is_at_0003_with_amendments_and_the_amends_link(store: Store) -> None:
    assert migrator.current(store.engine) == migrator.head(store.engine) == "0004"
    with store.engine.connect() as connection:
        names = {r[0] for r in connection.execute(text("SELECT name FROM sqlite_master WHERE type = 'table'"))}
        pairs = connection.execute(text("SELECT count(*) FROM memory_link_pairs WHERE relation = 'amends'")).scalar()
    assert {"memory_amendments", "memory_amendment_fts"} <= names and pairs == 1
    MemoryLinks(store).add(MemoryLink(relation=LinkRelation.AMENDS, source_type=NodeType.AMENDMENT,
                                      source_id="amd-1", target_type=NodeType.MEMORY, target_id="mem-1"))


def test_amendments_are_revisioned_and_the_original_is_untouched(store: Store, clock) -> None:
    records = _seed(store, clock)
    amendments = Amendments(store, clock)
    amendments.save(_amendment())
    amendments.save(_amendment(status="withdrawn"))
    assert [a.status.value for a in amendments.history("amd-1")] == ["applied", "withdrawn"]
    assert records.latest(SupervisorMemoryRecord, "mem-1").summary == f.memory_record()["summary"]
    with store.engine.begin() as connection, pytest.raises(DatabaseError, match="append-only"):
        connection.execute(text("UPDATE memory_amendments SET status = 'applied'"))


def test_search_returns_and_matches_the_effective_text(store: Store, clock) -> None:
    _seed(store, clock)
    Amendments(store, clock).save(_amendment())
    hits = search(store, "routines whenever", clock=lambda: 0)  # words only the amendment has
    assert [h.memory_id for h in hits] == ["mem-1"]
    assert hits[0].summary.startswith("Search routines before facts")
    original_words = search(store, "procedural questions", clock=lambda: 0)
    assert [h.summary for h in original_words] == [hits[0].summary]  # agents always read the overlay


def test_proposed_and_withdrawn_amendments_are_not_read(store: Store, clock) -> None:
    _seed(store, clock)
    amendments = Amendments(store, clock)
    amendments.save(_amendment(status="proposed"))
    assert search(store, "routines whenever", clock=lambda: 0) == []
    amendments.save(_amendment(status="applied"))
    amendments.save(_amendment(status="withdrawn"))
    assert search(store, "routines whenever", clock=lambda: 0) == []
    assert search(store, "procedural", clock=lambda: 0)[0].summary == f.memory_record()["summary"]


def test_effective_lookup_for_a_memory(store: Store, clock) -> None:
    records = _seed(store, clock)
    Amendments(store, clock).save(_amendment(title="Routines first for how-to questions"))
    view = Amendments(store).effective(records.latest(SupervisorMemoryRecord, "mem-1"))
    assert view.record.title == "Routines first for how-to questions" and view.amendment_ids == ("amd-1",)
    assert [a.amendment_id for a in Amendments(store).for_memory("mem-1")] == ["amd-1"]


def test_upgrade_from_0002_and_back(tmp_path) -> None:
    from butler_supervisor.storage.database import make_engine

    engine = make_engine(tmp_path / "old.sqlite")
    migrator.upgrade(engine, "0002")
    migrator.upgrade(engine)
    assert migrator.current(engine) == "0004"
    migrator.downgrade(engine, "0002")
    with engine.connect() as connection:
        names = {r[0] for r in connection.execute(text("SELECT name FROM sqlite_master WHERE type = 'table'"))}
        pairs = connection.execute(text("SELECT count(*) FROM memory_link_pairs WHERE relation = 'amends'")).scalar()
    assert "memory_amendments" not in names and pairs == 0
