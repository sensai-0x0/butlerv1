"""Backup, restore and doctor (task P1.6).

- Backup: SQLite online backup → sealed with the store key → `backups/supervisor-<µs>.bsvbak` (0600), keeping 7.
- Restore: open the sealed copy, prove its integrity, audit chain, key and workspace in a scratch directory, then
  atomically replace the live file. A backup that fails any check is never restored.
- Doctor: integrity, foreign keys, migration head, audit chain, key, plus a backup → restore drill.
"""

from __future__ import annotations

import os
import shutil
import sqlite3
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

from butler_supervisor.storage import migrator
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.clock import Clock, system_clock
from butler_supervisor.storage.crypto import Sealer, SealError
from butler_supervisor.storage.database import DB_NAME, Store, StoreError, integrity_ok, open_store

BACKUP_SUFFIX = ".bsvbak"
KEEP_BACKUPS = 7
PURPOSE = "backup:supervisor.sqlite"


def backup(store: Store, directory: Path | None = None, clock: Clock = system_clock, keep: int = KEEP_BACKUPS) -> Path:
    target_dir = directory or store.path.parent / "backups"
    target_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=target_dir) as scratch:
        copy = Path(scratch) / DB_NAME
        source = sqlite3.connect(store.path)
        try:
            destination = sqlite3.connect(copy)
            with destination:
                source.backup(destination)
            destination.close()
        finally:
            source.close()
        sealed = store.sealer.seal(copy.read_bytes(), PURPOSE)
    path = target_dir / f"supervisor-{clock():020d}{BACKUP_SUFFIX}"
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(descriptor, "wb") as handle:
        handle.write(sealed)
    _rotate(target_dir, keep)
    return path


def _rotate(directory: Path, keep: int) -> None:
    backups = sorted(directory.glob(f"supervisor-*{BACKUP_SUFFIX}"))
    for old in backups[:-keep] if keep > 0 else []:
        old.unlink()


def restore(backup_path: Path, store_dir: Path, key: bytes, workspace_id: str) -> None:
    """Verify a sealed backup fully, then replace the store in `store_dir` with it."""
    try:
        plaintext = Sealer(key).open(backup_path.read_bytes(), PURPOSE)
    except SealError as error:
        raise StoreError("backup cannot be opened with this key (wrong key or tampered)") from error
    with tempfile.TemporaryDirectory() as scratch:
        staging = Path(scratch) / "restore"
        staging.mkdir(mode=0o700)
        (staging / DB_NAME).write_bytes(plaintext)
        os.chmod(staging / DB_NAME, 0o600)
        candidate = open_store(staging, key, workspace_id)
        try:
            if not integrity_ok(candidate.engine) or not AuditLog(candidate).verify().ok:
                raise StoreError("backup failed integrity or audit-chain verification")
        finally:
            candidate.close()
        store_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
        for suffix in ("-wal", "-shm"):
            (store_dir / f"{DB_NAME}{suffix}").unlink(missing_ok=True)
        replacement = store_dir / f".{DB_NAME}.restoring"
        shutil.copyfile(staging / DB_NAME, replacement)
        os.chmod(replacement, 0o600)
        os.replace(replacement, store_dir / DB_NAME)


@dataclass
class DoctorReport:
    checks: dict[str, bool] = field(default_factory=dict)
    details: dict[str, str] = field(default_factory=dict)

    @property
    def ok(self) -> bool:
        return all(self.checks.values())


def doctor(store: Store, key: bytes, drill: bool = True) -> DoctorReport:
    report = DoctorReport()
    report.checks["integrity"] = integrity_ok(store.engine)
    current, head = migrator.current(store.engine), migrator.head(store.engine)
    report.checks["migrations_at_head"] = current == head
    report.details["revision"] = f"{current} (head {head})"
    chain = AuditLog(store).verify()
    report.checks["audit_chain"] = chain.ok
    report.details["audit_entries"] = str(chain.entries)
    mode = os.stat(store.path).st_mode & 0o777
    report.checks["file_private"] = mode == 0o600
    report.details["file_mode"] = oct(mode)
    if drill:
        report.checks["restore_drill"] = _drill(store, key)
    return report


def _drill(store: Store, key: bytes) -> bool:
    with tempfile.TemporaryDirectory() as scratch:
        root = Path(scratch)
        try:
            sealed = backup(store, root / "backups", keep=1)
            restore(sealed, root / "restored", key, store.workspace_id)
            restored = open_store(root / "restored", key, store.workspace_id)
        except (StoreError, SealError, sqlite3.Error):
            return False
        try:
            return AuditLog(restored).verify().entries == AuditLog(store).verify().entries
        finally:
            restored.close()
