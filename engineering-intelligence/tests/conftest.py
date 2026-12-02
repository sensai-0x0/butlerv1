from __future__ import annotations

from collections.abc import Iterator
from datetime import UTC, datetime, timedelta
from pathlib import Path

import pytest

from butler_intelligence.application import Workspace
from butler_intelligence.config import load_config
from butler_intelligence.domain.candidate import KnowledgeCandidate
from butler_intelligence.domain.evidence import Evidence, EvidenceKind
from butler_intelligence.domain.knowledge import KnowledgeKind
from butler_intelligence.storage.database import open_database

T0 = datetime(2026, 12, 1, 12, 0, tzinfo=UTC)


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


@pytest.fixture
def ws(tmp_path: Path, clock: FakeClock) -> Iterator[Workspace]:
    config = load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path)})
    workspace = Workspace(config=config, db=open_database(":memory:"), clock=clock)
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
