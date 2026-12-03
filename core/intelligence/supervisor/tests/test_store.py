"""Store opening, migrations, append-only guards, sealing and retention."""

from __future__ import annotations

import os
from pathlib import Path

import pytest
from alembic.autogenerate import compare_metadata
from alembic.runtime.migration import MigrationContext
from sqlalchemy import text
from sqlalchemy.exc import IntegrityError

from butler_supervisor.storage import migrator
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.crypto import Sealer, SealError
from butler_supervisor.storage.database import Store, StoreError, open_store
from butler_supervisor.storage.retention import DAY_US, purge_events
from butler_supervisor.storage.schema import METADATA
from conftest import START_US, SteppingClock


def test_store_is_private_migrated_and_bound_to_key_and_workspace(store: Store, store_dir: Path, key: bytes) -> None:
    assert os.stat(store.path).st_mode & 0o777 == 0o600
    assert migrator.current(store.engine) == migrator.head(store.engine) == "0002"
    store.close()
    with pytest.raises(StoreError, match="key"):
        open_store(store_dir, os.urandom(32), "ws-local")
    with pytest.raises(StoreError, match="workspace"):
        open_store(store_dir, key, "ws-other")
    open_store(store_dir, key, "ws-local").close()


def test_shared_directory_is_refused(tmp_path: Path, key: bytes) -> None:
    shared = tmp_path / "shared"
    shared.mkdir(mode=0o755)
    os.chmod(shared, 0o755)
    with pytest.raises(StoreError, match="not accessible"):
        open_store(shared, key, "ws-local")


def test_migrated_schema_matches_the_code_metadata(store: Store) -> None:
    ignored = {"supervisor_memory_fts", "alembic_version"}

    def include(obj, name, type_, reflected, compare_to) -> bool:
        return not (type_ == "table" and (name in ignored or name.startswith("supervisor_memory_fts_")))

    with store.engine.connect() as connection:
        context = MigrationContext.configure(connection, opts={"include_object": include})
        assert compare_metadata(context, METADATA) == []


def test_migration_downgrade_and_upgrade_round_trip(store: Store) -> None:
    migrator.downgrade(store.engine, "base")
    assert migrator.current(store.engine) is None
    migrator.upgrade(store.engine)
    assert migrator.current(store.engine) == "0002"


@pytest.fixture
def seeded(store: Store) -> Store:
    """One row in every guarded table kind, so row-level triggers have something to fire on."""
    import factories as f
    from butler_supervisor.domain.governance import ApprovalDecision, DeploymentRecord
    from butler_supervisor.domain.reflections import Finding
    from butler_supervisor.storage.events import EventStore
    from butler_supervisor.storage.records import RecordStore

    EventStore(store, SteppingClock()).ingest([f.event("goal.decided")])
    records = RecordStore(store, SteppingClock())
    records.save(Finding.model_validate(f.finding()))
    records.add_approval(ApprovalDecision.model_validate(f.approval()))
    records.add_deployment(DeploymentRecord.model_validate(f.deployment()))
    return store


@pytest.mark.parametrize("statement", [
    "UPDATE audit_events SET reason = 'edited'",
    "DELETE FROM audit_events",
    "UPDATE approval_decisions SET decision = 'rejected'",
    "DELETE FROM approval_decisions",
    "DELETE FROM deployment_records",
    "DELETE FROM supervisor_events",
    "UPDATE supervisor_events SET activity = 'x'",
    "DELETE FROM findings",
    "UPDATE findings SET status = 'resolved'",
    "DELETE FROM evidence_records",
])
def test_append_only_guards(seeded: Store, statement: str) -> None:
    with pytest.raises(IntegrityError), seeded.engine.begin() as connection:
        connection.execute(text(statement))


def test_sealing_binds_purpose_and_key(key: bytes) -> None:
    sealer = Sealer(key)
    blob = sealer.seal(b"evidence", "evidence_records:ev-1")
    assert sealer.open(blob, "evidence_records:ev-1") == b"evidence"
    for bad in (lambda: sealer.open(blob, "evidence_records:ev-2"), lambda: Sealer(os.urandom(32)).open(blob, "x"),
                lambda: sealer.open(blob[:-1] + bytes([blob[-1] ^ 1]), "evidence_records:ev-1"),
                lambda: sealer.open(b"junk", "x")):
        with pytest.raises(SealError):
            bad()
    with pytest.raises(ValueError):
        Sealer(b"short")


def test_retention_purges_old_events_and_audits_it(store: Store) -> None:
    from butler_supervisor.storage.events import EventStore
    from factories import event

    old = event("goal.decided", event_id="evt-old", occurred_at="2025-01-01T00:00:00Z")
    new = event("goal.decided", event_id="evt-new", occurred_at="2026-12-01T00:00:00Z")
    events = EventStore(store, SteppingClock())
    assert events.ingest([old, new]).accepted == 2
    report = purge_events(store, retention_days=180, clock=lambda: START_US + 2 * DAY_US)
    assert (report.events, report.dead_letters) == (1, 0)
    counts = events.counts()
    assert counts["supervisor_events"] == 1 and counts["ocel_event"] == 1
    with store.engine.connect() as connection:
        assert connection.execute(text("SELECT active FROM maintenance")).scalar() == 0
    chain = AuditLog(store).verify()
    assert chain.ok and chain.entries == 1
    with pytest.raises(ValueError):
        purge_events(store, retention_days=0)
