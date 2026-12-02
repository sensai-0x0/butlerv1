"""Throwaway PostgreSQL for tests: a private cluster on a Unix socket, or a server you provide.

Resolution order:
  1. BUTLER_INTEL_TEST_DATABASE_URL — an admin URL on an existing server (CI service container).
     The role must be able to CREATE DATABASE and CREATE ROLE.
  2. initdb/pg_ctl found via BUTLER_INTEL_PG_BINDIR, PATH, pg_config, or common install paths.
     The cluster listens on a Unix socket only (no TCP port) and is deleted afterwards.
Otherwise Postgres tests are skipped (and the coverage gate will say so).
"""

from __future__ import annotations

import glob
import os
import shutil
import subprocess
import tempfile
import uuid
from pathlib import Path

ENV_TEST_URL = "BUTLER_INTEL_TEST_DATABASE_URL"
ENV_BINDIR = "BUTLER_INTEL_PG_BINDIR"
TEMPLATE_DB = "butler_intel_template"
SOCKET_PORT = "54329"
BINDIR_GLOBS = (
    "/opt/homebrew/opt/postgresql@*/bin",
    "/usr/local/opt/postgresql@*/bin",
    "/usr/lib/postgresql/*/bin",
    "/Applications/Postgres.app/Contents/Versions/latest/bin",
)


def find_bindir() -> Path | None:
    candidates: list[str] = []
    if os.environ.get(ENV_BINDIR):
        candidates.append(os.environ[ENV_BINDIR])
    on_path = shutil.which("pg_ctl")
    if on_path:
        candidates.append(str(Path(on_path).parent))
    pg_config = shutil.which("pg_config")
    if pg_config:
        out = subprocess.run([pg_config, "--bindir"], capture_output=True, text=True, check=False)
        candidates.append(out.stdout.strip())
    for pattern in BINDIR_GLOBS:
        candidates.extend(sorted(glob.glob(pattern), reverse=True))
    for raw in candidates:
        path = Path(raw)
        if (path / "initdb").is_file() and (path / "pg_ctl").is_file():
            return path
    return None


class LocalCluster:
    """initdb + pg_ctl in a temp dir. Trust auth over a socket only this user can reach."""

    def __init__(self, bindir: Path, data_root: Path) -> None:
        self._bin = bindir
        self._data = data_root / "pgdata"
        # Unix socket paths are limited to ~103 bytes, so keep the socket dir short.
        self._sock = Path(tempfile.mkdtemp(prefix="bipg"))
        self._log = data_root / "postgres.log"

    def start(self) -> None:
        subprocess.run(
            [
                str(self._bin / "initdb"),
                "-D",
                str(self._data),
                "-A",
                "trust",
                "-U",
                "postgres",
                "--no-locale",
                "-E",
                "UTF8",
            ],
            check=True,
            capture_output=True,
        )
        os.chmod(self._sock, 0o700)
        opts = f"-p {SOCKET_PORT} -k {self._sock} -c listen_addresses='' -c fsync=off"
        subprocess.run(
            [str(self._bin / "pg_ctl"), "-D", str(self._data), "-o", opts, "-l", str(self._log), "-w", "start"],
            check=True,
            capture_output=True,
        )

    def admin_url(self) -> str:
        return f"postgresql://postgres@/postgres?host={self._sock}&port={SOCKET_PORT}"

    def stop(self) -> None:
        subprocess.run(
            [str(self._bin / "pg_ctl"), "-D", str(self._data), "-m", "immediate", "stop"],
            check=False,
            capture_output=True,
        )
        shutil.rmtree(self._sock, ignore_errors=True)


def with_dbname(url: str, dbname: str) -> str:
    from psycopg.conninfo import conninfo_to_dict, make_conninfo

    info = conninfo_to_dict(url)
    info["dbname"] = dbname
    return make_conninfo(**info)


def admin_execute(admin_url: str, sql: str) -> None:
    import psycopg

    with psycopg.connect(admin_url, autocommit=True) as conn:
        conn.execute(sql)


def create_template(admin_url: str) -> None:
    """A migrated template so each test's database is a cheap copy."""
    from butler_intelligence.storage.postgres.connection import connect, migrate

    admin_execute(admin_url, f"DROP DATABASE IF EXISTS {TEMPLATE_DB} WITH (FORCE)")
    admin_execute(admin_url, f"CREATE DATABASE {TEMPLATE_DB}")
    with connect(with_dbname(admin_url, TEMPLATE_DB)) as conn:
        migrate(conn)


def create_test_database(admin_url: str) -> tuple[str, str]:
    name = f"bi_test_{uuid.uuid4().hex[:12]}"
    admin_execute(admin_url, f"CREATE DATABASE {name} TEMPLATE {TEMPLATE_DB}")
    return name, with_dbname(admin_url, name)


def drop_database(admin_url: str, name: str) -> None:
    admin_execute(admin_url, f"DROP DATABASE IF EXISTS {name} WITH (FORCE)")
