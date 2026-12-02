"""Connection management and forward-only migrations."""

from __future__ import annotations

import os
import sqlite3
from collections.abc import Iterator
from contextlib import contextmanager
from importlib import resources
from pathlib import Path

MIGRATIONS_PACKAGE = "butler_intelligence.storage.migrations"
FTS5_SUFFIX = ".fts5.sql"
BUSY_TIMEOUT_MS = 2_000
DIR_MODE = 0o700
FILE_MODE = 0o600


class Database:
    """Thin owner of one sqlite3 connection. Use `open_database` to construct."""

    def __init__(self, conn: sqlite3.Connection) -> None:
        self._conn = conn
        self.fts5_enabled = _has_table(conn, "knowledge_fts")

    @property
    def conn(self) -> sqlite3.Connection:
        return self._conn

    @contextmanager
    def transaction(self) -> Iterator[sqlite3.Connection]:
        try:
            self._conn.execute("BEGIN IMMEDIATE")
            yield self._conn
            self._conn.execute("COMMIT")
        except BaseException:
            self._conn.execute("ROLLBACK")
            raise

    def close(self) -> None:
        self._conn.close()

    def __enter__(self) -> Database:
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()


def _has_table(conn: sqlite3.Connection, name: str) -> bool:
    row = conn.execute("SELECT 1 FROM sqlite_master WHERE name = ?", (name,)).fetchone()
    return row is not None


def fts5_available(conn: sqlite3.Connection) -> bool:
    try:
        conn.execute("CREATE VIRTUAL TABLE temp.__fts5_probe USING fts5(x)")
        conn.execute("DROP TABLE temp.__fts5_probe")
        return True
    except sqlite3.OperationalError:
        return False


def _migration_files() -> list[tuple[str, str]]:
    root = resources.files(MIGRATIONS_PACKAGE)
    files = [entry for entry in root.iterdir() if entry.name.endswith(".sql")]
    return sorted((entry.name, entry.read_text(encoding="utf-8")) for entry in files)


def migrate(conn: sqlite3.Connection) -> list[str]:
    """Apply pending migrations; returns the names applied in this call."""
    conn.execute("CREATE TABLE IF NOT EXISTS schema_migrations (name TEXT PRIMARY KEY, applied_at TEXT NOT NULL)")
    done = {row[0] for row in conn.execute("SELECT name FROM schema_migrations")}
    has_fts5 = fts5_available(conn)
    applied: list[str] = []
    for name, sql in _migration_files():
        if name in done:
            continue
        if name.endswith(FTS5_SUFFIX) and not has_fts5:
            continue  # retried on next open if FTS5 becomes available
        conn.executescript(f"BEGIN;\n{sql}\nINSERT INTO schema_migrations VALUES ('{name}', datetime('now'));\nCOMMIT;")
        applied.append(name)
    return applied


def _secure_path(path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(path.parent, DIR_MODE)
    if not path.exists():
        path.touch(mode=FILE_MODE)
    os.chmod(path, FILE_MODE)


def open_database(path: Path | str) -> Database:
    """Open (creating if needed) a migrated database. ':memory:' is supported for tests."""
    target = str(path)
    if target != ":memory:":
        _secure_path(Path(target))
    conn = sqlite3.connect(target, timeout=BUSY_TIMEOUT_MS / 1000, isolation_level=None)
    conn.row_factory = sqlite3.Row
    conn.execute(f"PRAGMA busy_timeout = {BUSY_TIMEOUT_MS}")
    conn.execute("PRAGMA foreign_keys = ON")
    if target != ":memory:":
        conn.execute("PRAGMA journal_mode = WAL")
    migrate(conn)
    return Database(conn)
