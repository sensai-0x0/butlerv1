"""Shared fixtures: a fresh sovereign store in a private temp directory with a deterministic stepping clock."""

from __future__ import annotations

import os
from collections.abc import Iterator
from pathlib import Path

import pytest

from butler_supervisor.storage.database import Store, open_store

START_US = 1_796_000_000_000_000  # 2026-12-01T…Z


class SteppingClock:
    """Each call advances one millisecond, so ordering is deterministic."""

    def __init__(self, start: int = START_US) -> None:
        self.now = start

    def __call__(self) -> int:
        self.now += 1_000
        return self.now


@pytest.fixture
def key() -> bytes:
    return os.urandom(32)


@pytest.fixture
def clock() -> SteppingClock:
    return SteppingClock()


@pytest.fixture
def store_dir(tmp_path: Path) -> Path:
    path = tmp_path / "store"
    path.mkdir(mode=0o700)
    return path


@pytest.fixture
def store(store_dir: Path, key: bytes) -> Iterator[Store]:
    opened = open_store(store_dir, key, "ws-local")
    yield opened
    opened.close()
