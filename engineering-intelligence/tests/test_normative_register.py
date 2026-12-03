"""Phase 7: the normative register mirrors ADRs and rules read-only; files stay the source of truth."""

from __future__ import annotations

from datetime import date
from pathlib import Path

import pytest

from butler_intelligence.application import Workspace
from butler_intelligence.application.normative_sync import sync_normative
from butler_intelligence.domain.memory import Authority
from butler_intelligence.domain.normative import NormKind, NormStatus, authority_of, parse_adr, parse_rule

REPO = Path(__file__).resolve().parents[2]
ADR_1 = """# ADR-0001: Use PostgreSQL for engineering memory

- **Status:** Accepted (Kalastra, 2026-12-02)
- **Date:** 2026-12-02

## Context
"""
ADR_2 = """# ADR-0002: Split knowledge by memory type

- **Status:** Proposed
- **Date:** 2026-12-03
- **Supersedes:** ADR-0001

## Context
"""
RULE = """---
paths:
  - "core/chrome/**"
---

# Chrome MV3 extension

Read the domain rule.
"""


def _project(root: Path) -> Path:
    adr = root / "docs" / "engineering-intelligence" / "adr"
    adr.mkdir(parents=True)
    (adr / "0001-use-postgresql.md").write_text(ADR_1)
    (adr / "0002-split-knowledge.md").write_text(ADR_2)
    (adr / "README.md").write_text("# index\n")
    (adr / "template.md").write_text("# ADR-NNNN: Title\n")
    rules = root / ".claude" / "rules"
    rules.mkdir(parents=True)
    (rules / "chrome.md").write_text(RULE)
    agents = root / ".agents" / "rules"
    agents.mkdir(parents=True)
    (agents / "bridge.md").write_text("# butler-bridge Rules\n\nApplies to the bridge.\n")
    return root


def test_parsing_adrs_and_rules() -> None:
    adr = parse_adr("docs/engineering-intelligence/adr/0002-split-knowledge.md", ADR_2)
    assert (adr.kind, adr.number, adr.status) == (NormKind.ADR, 2, NormStatus.PROPOSED)
    assert adr.title == "Split knowledge by memory type" and adr.decided_on == date(2026, 12, 3)
    assert adr.supersedes_numbers == (1,) and adr.id == "adr:0002-split-knowledge"
    rule = parse_rule(".claude/rules/chrome.md", RULE)
    assert (rule.kind, rule.status, rule.title) == (NormKind.RULE, NormStatus.IN_FORCE, "Chrome MV3 extension")
    assert rule.scope == ("core/chrome/**",) and rule.id == "rule:.claude/rules/chrome.md"
    assert authority_of(NormStatus.ACCEPTED) is Authority.APPROVED
    assert authority_of(NormStatus.PROPOSED) is Authority.PROVISIONAL
    assert authority_of(NormStatus.REMOVED) is Authority.RETIRED


def test_sync_mirrors_files_and_keeps_history(ws: Workspace, tmp_path: Path) -> None:
    root = _project(tmp_path / "proj")
    first = sync_normative(ws, root)
    assert first == {"added": 4, "updated": 0, "unchanged": 0, "removed": 0, "warnings": []}
    by_id = {n.id: n for n in ws.store.normative.list()}
    assert by_id["adr:0001-use-postgresql"].status is NormStatus.ACCEPTED
    assert ("adr:0002-split-knowledge", "adr:0001-use-postgresql", "supersedes") in {
        (x.source_ref, x.target_ref, x.relation.value) for x in ws.store.links.for_ref("adr:0002-split-knowledge")
    }
    assert sync_normative(ws, root)["unchanged"] == 4  # idempotent
    adr2 = root / "docs/engineering-intelligence/adr/0002-split-knowledge.md"
    adr2.write_text(ADR_2.replace("Proposed", "Accepted (Kalastra, 2026-12-04)"))
    (root / ".agents/rules/bridge.md").unlink()
    second = sync_normative(ws, root)
    assert (second["updated"], second["removed"]) == (1, 1)
    by_id = {n.id: n for n in ws.store.normative.list()}
    assert by_id["adr:0002-split-knowledge"].status is NormStatus.ACCEPTED
    assert by_id["rule:.agents/rules/bridge.md"].status is NormStatus.REMOVED  # kept, never deleted


def test_duplicate_adr_numbers_are_reported(ws: Workspace, tmp_path: Path) -> None:
    root = _project(tmp_path / "proj")
    (root / "docs/engineering-intelligence/adr/0002-another.md").write_text(ADR_2.replace("Split", "Other"))
    assert sync_normative(ws, root)["warnings"] == ["ADR-0002 is used by 2 files"]


def test_sync_of_this_repository(ws: Workspace) -> None:
    result = sync_normative(ws, REPO)
    kinds = {n.kind for n in ws.store.normative.list()}
    assert result["added"] >= 30 and kinds == {NormKind.ADR, NormKind.RULE}
    assert result["warnings"] == []


@pytest.mark.postgres
def test_register_is_read_only_outside_the_sync(pg_url: str, tmp_path: Path, clock) -> None:
    import psycopg

    from butler_intelligence.application import open_workspace
    from butler_intelligence.config import load_config

    config = load_config(env={"CLAUDE_PROJECT_DIR": str(tmp_path), "BUTLER_INTEL_DATABASE_URL": pg_url})
    with open_workspace(config, clock=clock) as ws:
        sync_normative(ws, _project(tmp_path / "proj"))
        conn = ws.store.conn
        for sql in (
            "UPDATE butler_intel.normative_sources SET status = 'rejected'",
            "DELETE FROM butler_intel.normative_sources",
        ):
            with pytest.raises(psycopg.errors.InsufficientPrivilege, match="read-only mirror"):
                conn.execute(sql)
        authority = conn.execute(
            "SELECT authority FROM butler_intel.memory_records WHERE ref = 'adr:0001-use-postgresql'"
        ).fetchone()["authority"]
        assert authority == "approved"
