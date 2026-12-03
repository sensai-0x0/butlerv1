"""Versioned sealed records, supervisor memory search, the audit chain, backup/restore/doctor and the CLI."""

from __future__ import annotations

import base64
import io
import json
import os
from pathlib import Path
from types import SimpleNamespace

import pytest
from sqlalchemy import text

import factories as f
from butler_supervisor import cli
from butler_supervisor.domain.bundles import BehaviourBundle
from butler_supervisor.domain.governance import ApprovalDecision, DeploymentRecord
from butler_supervisor.domain.memory import MemoryType, SupervisorMemoryRecord
from butler_supervisor.domain.proposals import ExperimentRun, ImprovementProposal
from butler_supervisor.domain.reflections import Finding, Reflection
from butler_supervisor.ops import backup, doctor, restore
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.database import Store, StoreError, open_store
from butler_supervisor.storage.events import EventStore
from butler_supervisor.storage.memory_search import fts_query, search
from butler_supervisor.storage.records import RecordStore
from conftest import SteppingClock


def test_versioned_records_append_revisions_and_audit(store: Store) -> None:
    records = RecordStore(store, SteppingClock())
    finding = Finding.model_validate(f.finding())
    assert records.save(finding) == 1
    revised = Finding.model_validate(f.finding() | {"status": "resolved"})
    assert records.save(revised) == 2
    assert records.latest(Finding, "find-1").status == "resolved"
    assert [r.status for r in records.history(Finding, "find-1")] == ["substantiated", "resolved"]
    assert records.latest(Finding, "missing") is None
    assert records.count("finding_evidence") == 2 and records.count("evidence_records") == 1
    records.save(Reflection.model_validate(f.reflection()))
    records.save(ImprovementProposal.model_validate(f.proposal()))
    chain = AuditLog(store).verify()
    assert chain.ok and chain.entries == 4


def test_sealed_bodies_do_not_leak(store: Store) -> None:
    RecordStore(store, SteppingClock()).save(Finding.model_validate(f.finding()))
    with store.engine.connect() as connection:
        sealed = connection.execute(text("SELECT record_sealed FROM findings")).scalar()
    assert b"procedural" not in sealed.lower()


def test_append_only_facts(store: Store) -> None:
    records = RecordStore(store, SteppingClock())
    records.add_experiment(ExperimentRun.model_validate(f.experiment()))
    records.add_approval(ApprovalDecision.model_validate(f.approval()))
    records.add_deployment(DeploymentRecord.model_validate(f.deployment()))
    bundle = BehaviourBundle.model_validate(f.bundle())
    assert records.add_bundle(bundle, "default") == bundle.version()
    assert records.add_bundle(bundle, "default") == bundle.version()  # idempotent
    assert records.count("experiment_metrics") == 2 and records.count("bundle_versions") == 1
    assert AuditLog(store).verify().entries == 3


def test_memory_search_latest_unexpired_typed(store: Store) -> None:
    records = RecordStore(store, SteppingClock())
    records.save(SupervisorMemoryRecord.model_validate(f.memory_record()))
    records.save(SupervisorMemoryRecord.model_validate(f.memory_record(
        memory_id="mem-2", memory_type="hypothesis", epistemic_status="hypothesis", title="Routines may be missing",
        summary="Procedural gap could be missing routines.", expires_at="2026-12-03T02:00:00Z")))
    records.save(SupervisorMemoryRecord.model_validate(f.memory_record(title="Procedural retrieval gap (revised)")))
    hits = search(store, "procedural memory", clock=lambda: 0)
    assert {h.memory_id for h in hits} == {"mem-1", "mem-2"}
    assert next(h for h in hits if h.memory_id == "mem-1").revision == 2  # latest revision only
    assert {h.memory_id for h in search(store, "procedural", types=[MemoryType.SEMANTIC], clock=lambda: 0)} == {"mem-1"}
    far_future = 2_000_000_000_000_000
    assert {h.memory_id for h in search(store, "procedural", clock=lambda: far_future)} == {"mem-1"}
    assert search(store, '"; DROP TABLE x; --', clock=lambda: 0) == []
    assert fts_query("NEAR(a b) OR *") is None or "NEAR(" not in fts_query("NEAR(a b) OR *")


def test_audit_chain_detects_tampering(store: Store) -> None:
    records = RecordStore(store, SteppingClock())
    records.save(Finding.model_validate(f.finding()))
    records.save(Reflection.model_validate(f.reflection()))
    with store.engine.begin() as connection:
        connection.execute(text("DROP TRIGGER audit_events_no_update"))
        connection.execute(text("UPDATE audit_events SET reason = 'rewritten' WHERE sequence = 1"))
    report = AuditLog(store).verify()
    assert not report.ok and report.first_bad_sequence == 1


def test_backup_restore_round_trip_and_rotation(store: Store, store_dir: Path, key: bytes, tmp_path: Path) -> None:
    RecordStore(store, SteppingClock()).save(Finding.model_validate(f.finding()))
    clock = SteppingClock()
    paths = [backup(store, tmp_path / "b", clock=clock, keep=3) for _ in range(5)]
    assert sorted(p.name for p in (tmp_path / "b").iterdir()) == sorted(p.name for p in paths[-3:])
    assert paths[-1].stat().st_mode & 0o777 == 0o600
    store.close()
    restore(paths[-1], tmp_path / "restored", key, "ws-local")
    restored = open_store(tmp_path / "restored", key, "ws-local")
    assert RecordStore(restored).latest(Finding, "find-1") is not None
    restored.close()
    with pytest.raises(StoreError, match="wrong key"):
        restore(paths[-1], tmp_path / "x", os.urandom(32), "ws-local")
    tampered = tmp_path / "tampered.bsvbak"
    data = bytearray(paths[-1].read_bytes())
    data[-1] ^= 1
    tampered.write_bytes(bytes(data))
    with pytest.raises(StoreError):
        restore(tampered, tmp_path / "y", key, "ws-local")


def test_doctor(store: Store, key: bytes) -> None:
    RecordStore(store, SteppingClock()).save(Finding.model_validate(f.finding()))
    report = doctor(store, key)
    assert report.ok, report.checks
    assert set(report.checks) == {"integrity", "migrations_at_head", "audit_chain", "file_private", "restore_drill"}


def test_cli_end_to_end(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture) -> None:
    key_b64 = base64.b64encode(os.urandom(32)).decode()
    directory = tmp_path / "cli-store"
    events_file = tmp_path / "events.json"
    events_file.write_text(json.dumps([f.event("model.call"), f.event("goal.decided")]))

    def run(*args: str) -> tuple[int, dict]:
        monkeypatch.setattr("sys.stdin", io.StringIO(key_b64 + "\n"))
        code = cli.main(["--dir", str(directory), "--key-from", "stdin", *args])
        out = capsys.readouterr().out
        return code, json.loads(out) if out.strip() else {}

    assert run("ingest", str(events_file)) == (0, {"accepted": 2, "duplicates": 0, "dead_lettered": 0})
    code, status = run("status")
    assert code == 0 and status["supervisor_events"] == 2 and status["revision"] == "0002"
    assert run("audit-verify")[1]["ok"] is True
    code, made = run("backup")
    assert code == 0 and Path(made["backup"]).exists()
    code, report = run("doctor")
    assert code == 0 and report["ok"] is True
    code, exported = run("export-ocel", str(tmp_path / "out.sqlite"))
    assert code == 0 and exported["tables"]["event"] == 2
    assert run("restore", made["backup"])[0] == 0
    monkeypatch.setattr("sys.stdin", io.StringIO("bm90LWEta2V5\n"))
    assert cli.main(["--dir", str(directory), "--key-from", "stdin", "status"]) == 2


def test_cli_inspects_the_app_store_read_only(tmp_path: Path, monkeypatch: pytest.MonkeyPatch,
                                              capsys: pytest.CaptureFixture) -> None:
    key = os.urandom(32)
    directory = tmp_path / "app-store"
    app = open_store(directory, key, "ws-3f9a")  # as Butler.app makes it: a keyed workspace the CLI cannot derive
    EventStore(app).ingest([f.event("model.call", workspace_id="ws-3f9a")])
    app.close()

    def run(*args: str, target: Path = directory) -> tuple[int, str]:
        monkeypatch.setattr("sys.stdin", io.StringIO(base64.b64encode(key).decode() + "\n"))
        code = cli.main(["--store", "app", "--dir", str(target), "--key-from", "stdin", *args])
        captured = capsys.readouterr()
        return code, captured.out + captured.err

    code, out = run("status")
    assert code == 0 and json.loads(out)["supervisor_events"] == 1  # workspace taken from the store itself
    assert run("audit-verify")[0] == 0
    for refused in (("ingest", str(tmp_path / "x.json")), ("restore", str(tmp_path / "x.bak")), ("backup",)):
        code, out = run(*refused)
        assert code == 2 and "read-only" in out
    code, out = run("status", target=tmp_path / "missing")
    assert code == 2 and not (tmp_path / "missing" / "supervisor.sqlite").exists()  # never creates a store


def test_cli_reads_the_app_keychain_item(monkeypatch: pytest.MonkeyPatch) -> None:
    seen: list[list[str]] = []

    def fake_run(argv: list[str], **_: object) -> SimpleNamespace:
        seen.append(argv)
        return SimpleNamespace(returncode=0, stdout=base64.b64encode(b"\x01" * 32).decode())

    monkeypatch.setattr("subprocess.run", fake_run)
    assert cli.read_key("keychain", store="app") == b"\x01" * 32
    assert seen[0][2:6] == ["-s", "com.metacogna.butler", "-a", "butler.supervisor.store"]
