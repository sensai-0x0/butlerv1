"""Fixtures: a throwaway socket-only PostgreSQL 16 cluster (one per session, a fresh database per test), an
in-memory keyring, a fixed clock, and approvers that say yes or no on demand.
"""

from __future__ import annotations

import shutil
import subprocess
import tempfile
import uuid
from collections.abc import Iterator
from datetime import UTC, datetime, timedelta
from pathlib import Path

import keyring
import pytest
from keyring.backend import KeyringBackend

from sensai_osint.store.cluster import Cluster, ClusterError, pg_bin
from sensai_osint.store.crypto import Sealer
from sensai_osint.store.repo import Store, connect


class MemoryKeyring(KeyringBackend):
    priority = 1

    def __init__(self) -> None:
        super().__init__()
        self.items: dict[tuple[str, str], str] = {}

    def get_password(self, service: str, username: str) -> str | None:
        return self.items.get((service, username))

    def set_password(self, service: str, username: str, password: str) -> None:
        self.items[(service, username)] = password

    def delete_password(self, service: str, username: str) -> None:
        self.items.pop((service, username), None)


@pytest.fixture(autouse=True)
def memory_keyring() -> Iterator[MemoryKeyring]:
    backend = MemoryKeyring()
    previous = keyring.get_keyring()
    keyring.set_keyring(backend)
    yield backend
    keyring.set_keyring(previous)


class Clock:
    def __init__(self, start: datetime = datetime(2026, 12, 3, 9, 0, tzinfo=UTC)) -> None:
        self.now = start

    def __call__(self) -> datetime:
        return self.now

    def advance(self, **delta: float) -> None:
        self.now = self.now + timedelta(**delta)


class Approver:
    def __init__(self, answer: str | None = "local_authentication:test") -> None:
        self.answer = answer
        self.asked: list[str] = []

    def confirm(self, reason: str) -> str | None:
        self.asked.append(reason)
        return self.answer


class Secrets:
    def __init__(self, values: dict[str, str] | None = None) -> None:
        self.values = values or {}

    def store_keys(self) -> tuple[bytes, bytes]:
        return b"s" * 32, b"l" * 32

    def secret(self, account: str) -> str | None:
        return self.values.get(account)


@pytest.fixture(scope="session")
def cluster() -> Iterator[Cluster]:
    try:
        pg_bin()
    except ClusterError:
        pytest.skip("PostgreSQL 16 binaries not installed")
    home = Path(tempfile.mkdtemp(prefix="sos ", dir="/tmp"))  # short (socket limit), with a space like the real home
    instance = Cluster(home=home)
    instance.start()
    yield instance
    instance.stop()
    shutil.rmtree(home, ignore_errors=True)


@pytest.fixture
def conninfo(cluster: Cluster) -> str:
    name = f"t_{uuid.uuid4().hex[:10]}"
    subprocess.run([str(pg_bin() / "createdb"), "-h", str(cluster.socket_dir), name], check=True,
                   capture_output=True)
    return cluster.conninfo(name)


@pytest.fixture
def clock() -> Clock:
    return Clock()


@pytest.fixture
def store(conninfo: str, clock: Clock) -> Iterator[Store]:
    connection = connect(conninfo)
    yield Store(connection, Sealer(b"s" * 32, b"l" * 32), clock)
    connection.close()
