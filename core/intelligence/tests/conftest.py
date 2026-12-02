from __future__ import annotations

import json
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[3]
FIXTURES = REPO_ROOT / "shared" / "schemas" / "fixtures" / "runtime"


def load_fixtures(kind: str) -> list[tuple[str, dict]]:
    return [(p.stem, json.loads(p.read_text())) for p in sorted((FIXTURES / kind).glob("*.json"))]


@pytest.fixture
def user_message() -> dict:
    return {"role": "user", "content": [{"type": "text", "text": "Summarise my week."}]}
