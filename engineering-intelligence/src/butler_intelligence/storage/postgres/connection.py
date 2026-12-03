"""PostgreSQL connections and forward-only, checksummed migrations."""

from __future__ import annotations

import hashlib
from importlib import resources

import psycopg
from psycopg.conninfo import conninfo_to_dict
from psycopg.rows import dict_row

SCHEMA = "butler_intel"
MIGRATIONS_PACKAGE = "butler_intelligence.storage.postgres.migrations"
APPLICATION_NAME = "butler-intel"
CONNECT_TIMEOUT_S = 5
STATEMENT_TIMEOUT_MS = 10_000
LOCK_TIMEOUT_MS = 5_000
# pg_advisory_xact_lock key so two processes never migrate at once ("butlintl").
MIGRATION_LOCK_KEY = 0x6275746C696E746C & 0x7FFFFFFFFFFFFFFF


class MigrationError(RuntimeError):
    """A migration was edited after it was applied, or the database is ahead of this code."""


def redacted(url: str) -> str:
    """host:port/dbname as user — never the password or other secrets in the conninfo."""
    try:
        info = conninfo_to_dict(url)
    except psycopg.ProgrammingError:
        return "<unparseable database url>"
    host = info.get("host") or "localhost"
    port = info.get("port") or "5432"
    return f"{info.get('user') or '?'}@{host}:{port}/{info.get('dbname') or '?'}"


def connect(url: str) -> psycopg.Connection:
    """Autocommit connection; units of work use `conn.transaction()` explicitly."""
    return psycopg.connect(
        url,
        autocommit=True,
        row_factory=dict_row,
        connect_timeout=CONNECT_TIMEOUT_S,
        application_name=APPLICATION_NAME,
        options=f"-c statement_timeout={STATEMENT_TIMEOUT_MS} -c lock_timeout={LOCK_TIMEOUT_MS}",
    )


def migration_files() -> list[tuple[str, str]]:
    root = resources.files(MIGRATIONS_PACKAGE)
    return sorted((e.name, e.read_text(encoding="utf-8")) for e in root.iterdir() if e.name.endswith(".sql"))


def _checksum(sql: str) -> str:
    return hashlib.sha256(sql.encode("utf-8")).hexdigest()


def migrate(conn: psycopg.Connection, until: str | None = None) -> list[str]:
    """Apply pending migrations in one transaction; returns the names applied by this call.

    `until` stops after the named migration (tests use it to build a database at an older version).
    """
    files = migration_files()
    known = {name for name, _ in files}
    applied: list[str] = []
    with conn.transaction():
        conn.execute("SELECT pg_advisory_xact_lock(%s)", (MIGRATION_LOCK_KEY,))
        conn.execute(f"CREATE SCHEMA IF NOT EXISTS {SCHEMA}")
        conn.execute(
            f"CREATE TABLE IF NOT EXISTS {SCHEMA}.schema_migrations ("
            " name text PRIMARY KEY, checksum text NOT NULL, applied_at timestamptz NOT NULL DEFAULT now())"
        )
        rows = conn.execute(f"SELECT name, checksum FROM {SCHEMA}.schema_migrations").fetchall()
        done = {r["name"]: r["checksum"] for r in rows}
        unknown = sorted(set(done) - known)
        if unknown:
            raise MigrationError(f"database has migrations this code does not know: {', '.join(unknown)}")
        for name, sql in files:
            if until is not None and name > until:
                break
            checksum = _checksum(sql)
            if name in done:
                if done[name] != checksum:
                    raise MigrationError(f"migration {name} changed after it was applied; add a new migration")
                continue
            conn.execute(sql)  # no parameters, so psycopg sends it as one multi-statement script
            conn.execute(f"INSERT INTO {SCHEMA}.schema_migrations (name, checksum) VALUES (%s, %s)", (name, checksum))
            applied.append(name)
    return applied


def applied_migrations(conn: psycopg.Connection) -> list[str]:
    rows = conn.execute(f"SELECT name FROM {SCHEMA}.schema_migrations ORDER BY name").fetchall()
    return [r["name"] for r in rows]
