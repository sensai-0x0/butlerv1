"""Known gaps after S9, crash recovery: multi-record writes are atomic, an unexpected error answers `internal`
instead of ending the server, and a store migrated by a newer build is refused with a clear reason."""

from __future__ import annotations

import io
from datetime import timedelta
from pathlib import Path
from typing import Any

import pytest
from sqlalchemy import text

from butler_supervisor import diagnostics
from butler_supervisor.api.server import SupervisorServer
from butler_supervisor.application import findings as findings_module
from butler_supervisor.application.governance import Governance
from butler_supervisor.application.proposals import ProposalBook
from butler_supervisor.application.reflect import Reflector
from butler_supervisor.domain.reflections import Reflection
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.database import Store, StoreError, make_engine, open_existing_store, open_store
from butler_supervisor.storage.events import EventStore
from butler_supervisor.storage.records import RecordStore
from test_governance import NOW, POLICY, PUBLIC, Clock, promotion, sign, waiting  # noqa: F401 - fixture
from test_reflection import BASE, failing_session
from test_reflection import Clock as ReflectClock
from test_server import hello, request, run


class Boom(RuntimeError):
    pass


def _rows(store: Store, table: str) -> int:
    with store.connect() as connection:
        return connection.execute(text(f"SELECT count(*) FROM {table}")).scalar_one()


def test_a_unit_of_work_commits_everything_or_nothing(store: Store) -> None:
    audit_before = _rows(store, "audit_events")
    with pytest.raises(Boom), store.unit_of_work():
        with store.begin() as connection:
            connection.execute(text("INSERT INTO store_meta (key, value) VALUES ('probe', 'x')"))
        with store.connect() as connection:  # reads inside the unit see its own writes
            assert connection.execute(text("SELECT value FROM store_meta WHERE key = 'probe'")).scalar() == "x"
        raise Boom
    with store.connect() as connection:
        assert connection.execute(text("SELECT value FROM store_meta WHERE key = 'probe'")).scalar() is None
    assert _rows(store, "audit_events") == audit_before
    assert AuditLog(store).verify().ok


def test_a_crash_between_approval_and_move_leaves_nothing(store: Store, waiting, monkeypatch) -> None:  # noqa: F811
    governance = Governance(store, POLICY, PUBLIC, Clock())
    monkeypatch.setattr(ProposalBook, "save", lambda *_: (_ for _ in ()).throw(Boom()))
    with pytest.raises(Boom):
        governance.record_approval(sign(waiting))
    monkeypatch.undo()
    assert _rows(store, "approval_decisions") == 0
    assert governance.proposals.latest(waiting.proposal_id).status == "awaiting_approval"
    assert governance.record_approval(sign(waiting)).status == "approved"  # a retry goes through cleanly


def test_a_crash_mid_promotion_leaves_no_deployment(store: Store, waiting, monkeypatch) -> None:  # noqa: F811
    governance = Governance(store, POLICY, PUBLIC, Clock())
    approval = sign(waiting)
    governance.record_approval(approval)
    real_save = ProposalBook.save

    def save_then_crash(self: ProposalBook, proposal: Any) -> Any:
        if proposal.status == "promoted":
            raise Boom
        return real_save(self, proposal)

    monkeypatch.setattr(ProposalBook, "save", save_then_crash)
    with pytest.raises(Boom):
        governance.record_deployment(promotion(waiting, approval))
    monkeypatch.undo()
    assert governance.deployments() == []
    assert governance.proposals.latest(waiting.proposal_id).status == "approved"
    assert governance.record_deployment(promotion(waiting, approval)).status == "monitoring"


def test_a_crash_while_recording_findings_leaves_no_reflection(store: Store, monkeypatch) -> None:
    clock = ReflectClock(BASE + timedelta(hours=1))
    EventStore(store, clock).ingest(failing_session())
    monkeypatch.setattr(findings_module.FindingBook, "record", lambda *_: (_ for _ in ()).throw(Boom()))
    with pytest.raises(Boom):
        Reflector(store, POLICY, "reflect", None, clock).reflect("sess-a")
    monkeypatch.undo()
    assert _rows(store, "reflections") == 0 and _rows(store, "findings") == 0
    outcome = Reflector(store, POLICY, "reflect", None, clock).reflect("sess-a")
    assert RecordStore(store).latest(Reflection, outcome.result.reflection_id) is not None


def test_an_unexpected_error_answers_internal_and_keeps_serving(store_dir: Path, monkeypatch) -> None:
    stream = io.StringIO()
    diagnostics.configure(stream=stream)
    server = SupervisorServer(store_dir)
    monkeypatch.setitem(server.handlers, "supervisor.status",
                        lambda _params: (_ for _ in ()).throw(KeyError("secret note text")))
    code, replies = run(server, hello(), request("s", "supervisor.status"), request("q", "supervisor.shutdown"))
    assert code == 0
    by = {r["in_reply_to"]: r for r in replies}
    assert by["s"]["error"]["code"] == "internal" and by["s"]["error"]["retryable"] is True
    assert by["q"]["result"] == {"ok": True}
    err = stream.getvalue()
    assert "request_failed" in err and "KeyError" in err and "secret note text" not in err


def test_a_store_from_a_newer_build_is_refused_clearly(store_dir: Path, key: bytes) -> None:
    store = open_store(store_dir, key, "ws-local")
    with store.engine.begin() as connection:
        connection.execute(text("UPDATE alembic_version SET version_num = '9999_from_the_future'"))
    store.close()
    for opener in (lambda: open_store(store_dir, key, "ws-local"), lambda: open_existing_store(store_dir, key)):
        with pytest.raises(StoreError, match="newer Supervisor"):
            opener()
    with make_engine(store_dir / "supervisor.sqlite").connect() as connection:
        assert connection.execute(text("SELECT version_num FROM alembic_version")).scalar() == "9999_from_the_future"
