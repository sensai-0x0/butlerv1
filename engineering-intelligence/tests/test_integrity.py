"""Phase 9: deterministic memory integrity checks (files without a database; the store with one)."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

import pytest

from butler_intelligence import cli
from butler_intelligence.application import Workspace
from butler_intelligence.application.approve_knowledge import approve
from butler_intelligence.application.check_integrity import db_findings, file_findings
from butler_intelligence.application.flush_journal import export_snapshot
from butler_intelligence.application.normative_sync import sync_normative
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.domain.evidence import Evidence, EvidenceKind
from butler_intelligence.domain.knowledge import KnowledgeKind
from conftest import make_candidate

REPO = Path(__file__).resolve().parents[2]
ADR_DIR = "docs/engineering-intelligence/adr"


def _project(root: Path) -> Path:
    adr = root / ADR_DIR
    adr.mkdir(parents=True)
    (adr / "0001-postgres.md").write_text("# ADR-0001: Use PostgreSQL\n\n- **Status:** Accepted (a, 2026-12-01)\n")
    (adr / "0002-split.md").write_text(
        "# ADR-0002: Split knowledge\n\n- **Status:** Superseded\n- **Supersedes:** ADR-0001\n"
    )
    (root / ".claude" / "rules").mkdir(parents=True)
    (root / ".claude/rules/memory.md").write_text("# Memory\n\nSee ADR-0001 and ADR-0002.\n")
    return root


def _codes(findings) -> set[str]:
    return {f.code for f in findings}


def test_clean_files_have_no_findings(tmp_path: Path) -> None:
    assert file_findings(_project(tmp_path)) == []


def test_file_checks_catch_duplicates_and_broken_references(tmp_path: Path) -> None:
    root = _project(tmp_path)
    (root / ADR_DIR / "0002-other.md").write_text("# ADR-0002: Other\n\n- **Status:** Proposed\n")
    (root / ".claude/rules/memory.md").write_text("# Memory\n\nSee ADR-0042.\n")
    (root / ADR_DIR / "0003-x.md").write_text("# ADR-0003: X\n\n- **Status:** Proposed\n- **Supersedes:** ADR-0077\n")
    findings = file_findings(root)
    assert _codes(findings) == {"duplicate-adr-number", "broken-adr-reference"}
    assert all(f.severity == "error" for f in findings)
    messages = " ".join(f.message for f in findings)
    assert "ADR-0042" in messages and "ADR-0077" in messages and "ADR-0002 is used by 2 files" in messages


def test_this_repository_has_clean_files() -> None:
    assert [f"{f.code}: {f.message}" for f in file_findings(REPO)] == []


def test_store_checks(ws: Workspace, tmp_path: Path) -> None:
    root = _project(tmp_path / "proj")
    sync_normative(ws, root)
    export_snapshot(ws)
    assert [f for f in db_findings(ws, root) if f.severity == "error"] == []
    stale = make_candidate(
        key="rule/superseded-source", evidence=(Evidence(EvidenceKind.DOC, f"{ADR_DIR}/0002-split.md"),)
    )
    approve(ws, propose(ws, stale).id, "alex", "cites an ADR")
    decision = make_candidate(
        key="decision/no-adr",
        kind=KnowledgeKind.DECISION,
        title="Use bun",
        body="Bun is the only package manager in this repository.",
    )
    approve(ws, propose(ws, decision).id, "alex", "team decision")
    twin = make_candidate(key="rule/twin-of-superseded", evidence=stale.evidence)
    approve(ws, propose(ws, twin).id, "alex", "same text, other key")
    (root / ADR_DIR / "0001-postgres.md").write_text("# ADR-0001: Use PostgreSQL 16\n\n- **Status:** Accepted\n")
    export_snapshot(ws)
    codes = _codes(db_findings(ws, root))
    assert {"superseded-decision-cited", "decision-without-adr", "near-duplicate", "normative-register-stale"} <= codes


def test_secrets_in_memory_are_errors(ws: Workspace, tmp_path: Path) -> None:
    from butler_intelligence.domain.experience import Experience, ExperienceKind
    from conftest import T0

    ws.experiences.add(
        Experience(
            id="exp_s",
            session_id="s",
            kind=ExperienceKind.PROMPT,
            source="hook",
            summary="token " + "AKIA" + "ABCDEFGHIJKLMNOP",
            occurred_at=T0,
        )
    )
    found = [f for f in db_findings(ws, _project(tmp_path)) if f.code == "secret-in-memory"]
    assert found and found[0].severity == "error" and found[0].ref == "exp_s"
    assert "AKIA" not in found[0].message  # the finding never repeats the secret


def test_stop_hook_runs_file_checks_after_memory_doc_edits(tmp_path: Path) -> None:
    import importlib.util

    from butler_intelligence.domain.experience import Experience, ExperienceKind
    from conftest import T0

    hooks = REPO / ".claude" / "hooks"
    sys.path.insert(0, str(hooks))
    spec = importlib.util.spec_from_file_location("stop_check_integrity_test", hooks / "stop_check.py")
    assert spec and spec.loader
    stop_check = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(stop_check)
    root = _project(tmp_path)
    edit = Experience(
        session_id="s",
        kind=ExperienceKind.TOOL_USE,
        summary="Edit",
        source="hook",
        attributes=(("path", ".claude/rules/memory.md"), ("tool", "Edit")),
        occurred_at=T0,
    )
    code_edit = Experience(
        session_id="s",
        kind=ExperienceKind.TOOL_USE,
        summary="Edit",
        source="hook",
        attributes=(("path", "core/chrome/src/a.ts"), ("tool", "Edit")),
        occurred_at=T0,
    )
    assert stop_check.integrity_reminder([edit], root) == ""  # clean files: nothing to say
    (root / ".claude/rules/memory.md").write_text("# Memory\n\nSee ADR-0099.\n")
    assert "ADR-0099 does not exist" in stop_check.integrity_reminder([edit], root)
    assert stop_check.integrity_reminder([code_edit], root) == ""  # only memory docs trigger the check


def test_check_files_command_and_gate_script(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, capsys) -> None:
    root = _project(tmp_path)
    monkeypatch.setenv("CLAUDE_PROJECT_DIR", str(root))
    monkeypatch.delenv("BUTLER_INTEL_DATABASE_URL", raising=False)
    assert cli.main(["--json", "check-files"]) == 0
    (root / ".claude/rules/memory.md").write_text("# Memory\n\nSee ADR-0099.\n")
    assert cli.main(["--json", "check-files"]) == cli.EXIT_GATE_FAILED
    script = REPO / ".agents/skills/butler-memory-curation/scripts/check_memory_files.py"
    out = subprocess.run(
        [sys.executable, str(script), "--repo-root", str(root), "--json"], capture_output=True, text=True, check=False
    )
    result = json.loads(out.stdout)
    assert out.returncode == 1 and result["ok"] is False and "ADR-0099" in result["errors"][0]
