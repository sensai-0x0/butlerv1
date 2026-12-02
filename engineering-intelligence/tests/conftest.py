from __future__ import annotations

import os
from collections.abc import Iterator
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest

import pg_server
from butler_intelligence.application import Workspace
from butler_intelligence.config import load_config
from butler_intelligence.domain.candidate import KnowledgeCandidate
from butler_intelligence.domain.evidence import Evidence, EvidenceKind
from butler_intelligence.domain.knowledge import KnowledgeKind
from butler_intelligence.storage.memory import InMemoryStore

T0 = datetime(2026, 12, 1, 12, 0, tzinfo=UTC)
BACKENDS = ("memory", "postgres")


class FakeClock:
    def __init__(self, start: datetime = T0) -> None:
        self.now = start

    def __call__(self) -> datetime:
        return self.now

    def advance(self, **kwargs: float) -> None:
        self.now = self.now + timedelta(**kwargs)


@pytest.fixture
def clock() -> FakeClock:
    return FakeClock()


@pytest.fixture(scope="session")
def pg_admin_url(tmp_path_factory: pytest.TempPathFactory) -> Iterator[str]:
    provided = os.environ.get(pg_server.ENV_TEST_URL)
    cluster = None
    if provided:
        admin = provided
    else:
        bindir = pg_server.find_bindir()
        if bindir is None:
            pytest.skip("PostgreSQL not available: set BUTLER_INTEL_TEST_DATABASE_URL or install initdb/pg_ctl")
        cluster = pg_server.LocalCluster(bindir, tmp_path_factory.mktemp("pg"))
        cluster.start()
        admin = cluster.admin_url()
    try:
        pg_server.create_template(admin)
        yield admin
    finally:
        if cluster is not None:
            cluster.stop()


@pytest.fixture
def pg_url(pg_admin_url: str) -> Iterator[str]:
    """A fresh, migrated database per test."""
    name, url = pg_server.create_test_database(pg_admin_url)
    yield url
    pg_server.drop_database(pg_admin_url, name)


@pytest.fixture(params=BACKENDS)
def ws(request: pytest.FixtureRequest, tmp_path: Path, clock: FakeClock) -> Iterator[Workspace]:
    """The same use-case tests run against both adapters of the MemoryStore port."""
    if request.param == "memory":
        config = load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path)})
        workspace = Workspace(config=config, store=InMemoryStore(), clock=clock)
    else:
        url = request.getfixturevalue("pg_url")
        config = load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path), "BUTLER_INTEL_DATABASE_URL": url})
        from butler_intelligence.application import open_workspace

        workspace = open_workspace(config, clock=clock)
    yield workspace
    workspace.close()


def make_candidate(key: str = "rule/mv3-permissions", **overrides: object) -> KnowledgeCandidate:
    fields: dict[str, object] = {
        "key": key,
        "kind": KnowledgeKind.RULE,
        "title": "Chrome MV3 permission allow-list",
        "body": "Only request activeTab, scripting, sidePanel, contextMenus, storage, nativeMessaging.",
        "proposed_by": "agent:test",
        "source_session": "s1",
        "evidence": (Evidence(EvidenceKind.DOC, ".agents/rules/chrome.md"),),
        "scope": ("core/chrome/",),
        "confidence": 0.9,
    }
    fields.update(overrides)
    return KnowledgeCandidate(**fields)  # type: ignore[arg-type]
