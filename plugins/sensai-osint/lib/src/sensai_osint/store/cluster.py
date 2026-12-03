"""The dedicated PostgreSQL cluster: Unix socket only (no TCP), peer authentication, private 0700 directories.

Lives under ~/Library/Application Support/sensai-osint (on the FileVault-encrypted system volume); person data is
additionally sealed per row. `doctor` reports whether FileVault is on.
"""

from __future__ import annotations

import os
import shutil
import subprocess
from dataclasses import dataclass
from pathlib import Path

from psycopg.conninfo import make_conninfo

PG_BIN_CANDIDATES = (Path("/opt/homebrew/opt/postgresql@16/bin"), Path("/usr/local/opt/postgresql@16/bin"))
DEFAULT_HOME = Path.home() / "Library" / "Application Support" / "sensai-osint"
DATABASE = "sensai_osint"


class ClusterError(Exception):
    pass


def pg_bin() -> Path:
    for candidate in PG_BIN_CANDIDATES:
        if (candidate / "pg_ctl").exists():
            return candidate
    found = shutil.which("pg_ctl")
    if found:
        return Path(found).parent
    raise ClusterError("PostgreSQL 16 is not installed (brew install postgresql@16)")


@dataclass(frozen=True)
class Cluster:
    home: Path = DEFAULT_HOME

    @property
    def data(self) -> Path:
        return self.home / "pg"

    @property
    def socket_dir(self) -> Path:
        return self.home / "run"

    @property
    def log(self) -> Path:
        return self.home / "postgres.log"

    def _run(self, *argv: str, check: bool = True) -> subprocess.CompletedProcess[str]:
        proc = subprocess.run([str(pg_bin() / argv[0]), *argv[1:]], capture_output=True, text=True, check=False,
                              env={**os.environ, "LC_ALL": "C"})
        if check and proc.returncode != 0:
            raise ClusterError(f"{argv[0]} failed: {(proc.stderr or proc.stdout).strip()[:500]}")
        return proc

    def initialised(self) -> bool:
        return (self.data / "PG_VERSION").exists()

    def init(self) -> None:
        if self.initialised():
            return
        for directory in (self.home, self.socket_dir):
            directory.mkdir(mode=0o700, parents=True, exist_ok=True)
            os.chmod(directory, 0o700)
        if len(str(self.socket_dir / ".s.PGSQL.5432")) > 100:
            raise ClusterError("socket path too long for a Unix socket; choose a shorter home")
        self._run("initdb", "-D", str(self.data), "-A", "peer", "-U", _user(), "--encoding=UTF8", "--no-instructions")
        with (self.data / "postgresql.conf").open("a", encoding="utf-8") as conf:
            conf.write(
                "\n# sensai-osint: no network listener, private socket only\n"
                "listen_addresses = ''\n"
                f"unix_socket_directories = '{self.socket_dir}'\n"
                "unix_socket_permissions = 0700\n"
                "password_encryption = scram-sha-256\n"
                "log_statement = 'none'\nlog_min_duration_statement = -1\n"
            )

    def running(self) -> bool:
        return self.initialised() and self._run("pg_ctl", "-D", str(self.data), "status", check=False).returncode == 0

    def start(self) -> None:
        self.init()
        if not self.running():
            self._run("pg_ctl", "-D", str(self.data), "-l", str(self.log), "-w", "-t", "30", "start")
        if self._run("psql", "-h", str(self.socket_dir), "-d", "postgres", "-tAc",
                     f"SELECT 1 FROM pg_database WHERE datname = '{DATABASE}'").stdout.strip() != "1":
            self._run("createdb", "-h", str(self.socket_dir), DATABASE)

    def stop(self) -> None:
        if self.running():
            self._run("pg_ctl", "-D", str(self.data), "-m", "fast", "-w", "stop")

    def conninfo(self, dbname: str = DATABASE) -> str:
        """Properly quoted: the default home contains a space ("Application Support")."""
        return make_conninfo(host=str(self.socket_dir), dbname=dbname, user=_user())


def _user() -> str:
    return os.environ.get("USER") or Path.home().name


def filevault_on() -> bool | None:
    try:
        out = subprocess.run(["/usr/bin/fdesetup", "status"], capture_output=True, text=True, timeout=10).stdout
    except (OSError, subprocess.TimeoutExpired):
        return None
    return "On" in out
