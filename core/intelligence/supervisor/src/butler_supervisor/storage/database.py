"""Opening the sovereign store: private file permissions, hardened pragmas, migrations, key check."""

from __future__ import annotations

import base64
import os
import stat
from collections.abc import Iterator
from contextlib import contextmanager
from contextvars import ContextVar
from dataclasses import dataclass
from pathlib import Path

from sqlalchemy import Connection, Engine, create_engine, event, select, text

from butler_supervisor.storage import migrator
from butler_supervisor.storage.crypto import KEY_CHECK_PLAINTEXT, KEY_CHECK_PURPOSE, Sealer, SealError
from butler_supervisor.storage.schema import TABLES

DB_NAME = "supervisor.sqlite"
PRAGMAS = (
    "PRAGMA foreign_keys = ON",
    "PRAGMA journal_mode = WAL",
    "PRAGMA synchronous = FULL",
    "PRAGMA secure_delete = ON",
    "PRAGMA busy_timeout = 5000",
    "PRAGMA trusted_schema = OFF",
)


# The open unit of work, if any: (engine, connection). Writes and reads made through `Store.begin` /
# `Store.connect` while it is open join it, so a multi-record change commits or rolls back as one.
_UNIT: ContextVar[tuple[Engine, Connection] | None] = ContextVar("supervisor_unit_of_work", default=None)


class StoreError(Exception):
    """The store is unusable: wrong permissions, failed integrity check, wrong key or wrong workspace."""


@dataclass(frozen=True)
class Store:
    engine: Engine
    sealer: Sealer
    workspace_id: str
    path: Path

    def close(self) -> None:
        self.engine.dispose()

    def _ambient(self) -> Connection | None:
        unit = _UNIT.get()
        return unit[1] if unit is not None and unit[0] is self.engine else None

    @contextmanager
    def begin(self) -> Iterator[Connection]:
        """A write transaction, or the open unit of work's connection (which commits when the unit does)."""
        ambient = self._ambient()
        if ambient is not None:
            yield ambient
            return
        with self.engine.begin() as connection:
            yield connection

    @contextmanager
    def connect(self) -> Iterator[Connection]:
        """A read connection; inside a unit of work, its connection, so reads see the unit's own writes."""
        ambient = self._ambient()
        if ambient is not None:
            yield ambient
            return
        with self.engine.connect() as connection:
            yield connection

    @contextmanager
    def unit_of_work(self) -> Iterator[Connection]:
        """Everything written inside commits together or not at all (a crash leaves no half-made change).
        Nested units join the outer one."""
        ambient = self._ambient()
        if ambient is not None:
            yield ambient
            return
        with self.engine.begin() as connection:
            token = _UNIT.set((self.engine, connection))
            try:
                yield connection
            finally:
                _UNIT.reset(token)


def _private_directory(directory: Path) -> None:
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    info = directory.stat()
    if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) & 0o077:
        raise StoreError("store directory must be owned by this user and not accessible to others")


def _tighten(path: Path) -> None:
    for candidate in (path, path.with_name(path.name + "-wal"), path.with_name(path.name + "-shm")):
        if candidate.exists():
            os.chmod(candidate, 0o600)


def make_engine(path: Path) -> Engine:
    engine = create_engine(f"sqlite:///{path}", future=True)

    @event.listens_for(engine, "connect")
    def _configure(dbapi_connection, _record) -> None:
        dbapi_connection.isolation_level = None  # let SQLAlchemy issue BEGIN explicitly
        cursor = dbapi_connection.cursor()
        for pragma in PRAGMAS:
            cursor.execute(pragma)
        cursor.close()

    @event.listens_for(engine, "begin")
    def _begin(connection) -> None:
        connection.exec_driver_sql("BEGIN IMMEDIATE")

    return engine


def open_store(directory: Path, key: bytes, workspace_id: str) -> Store:
    """Open (creating and migrating if needed) the store, then prove the key and workspace match."""
    _private_directory(directory)
    path = directory / DB_NAME
    previous = os.umask(0o077)
    try:
        engine = make_engine(path)
        with engine.connect() as connection:
            if connection.exec_driver_sql("PRAGMA integrity_check").scalar() != "ok":
                raise StoreError("integrity check failed")
        _refuse_newer(engine)
        migrator.upgrade(engine)
    finally:
        os.umask(previous)
    _tighten(path)
    sealer = Sealer(key)
    _bind_identity(engine, sealer, workspace_id)
    return Store(engine, sealer, workspace_id, path)


def _refuse_newer(engine: Engine) -> None:
    current = migrator.current(engine)
    if current is not None and not migrator.known(engine, current):
        engine.dispose()
        raise StoreError(f"the store was updated by a newer Supervisor (schema {current[:32]}); "
                         "update Butler to open it, the store has not been changed")


def open_existing_store(directory: Path, key: bytes) -> Store:
    """Open a store someone else owns (Butler.app's) for inspection: never create or migrate it, prove the key,
    and adopt the workspace it is bound to (Butler binds a keyed workspace reference the CLI cannot derive)."""
    path = directory / DB_NAME
    if not path.is_file():
        raise StoreError("no Supervisor store in that directory")
    engine = make_engine(path)
    with engine.connect() as connection:
        if connection.exec_driver_sql("PRAGMA integrity_check").scalar() != "ok":
            raise StoreError("integrity check failed")
        rows = {k: v for k, v in connection.execute(select(TABLES["store_meta"].c.key, TABLES["store_meta"].c.value))}
    _refuse_newer(engine)
    sealer = Sealer(key)
    if "key_check" not in rows or "workspace_id" not in rows:
        raise StoreError("the store has no identity yet")
    try:
        sealer.open(base64.b64decode(rows["key_check"]), KEY_CHECK_PURPOSE)
    except SealError as error:
        raise StoreError("store key does not match this store") from error
    return Store(engine, sealer, rows["workspace_id"], path)


def _bind_identity(engine: Engine, sealer: Sealer, workspace_id: str) -> None:
    meta = TABLES["store_meta"]
    with engine.begin() as connection:
        rows = {key: value for key, value in connection.execute(select(meta.c.key, meta.c.value))}
        if "key_check" not in rows:
            check = base64.b64encode(sealer.seal(KEY_CHECK_PLAINTEXT, KEY_CHECK_PURPOSE)).decode()
            connection.execute(meta.insert(), [{"key": "key_check", "value": check},
                                               {"key": "workspace_id", "value": workspace_id}])
            return
    try:
        sealer.open(base64.b64decode(rows["key_check"]), KEY_CHECK_PURPOSE)
    except SealError as error:
        raise StoreError("store key does not match this store") from error
    if rows.get("workspace_id") != workspace_id:
        raise StoreError("store belongs to a different workspace")


def integrity_ok(engine: Engine) -> bool:
    with engine.connect() as connection:
        if connection.exec_driver_sql("PRAGMA integrity_check").scalar() != "ok":
            return False
        return not connection.execute(text("PRAGMA foreign_key_check")).fetchall()
