"""Phase 11: memory evaluation beyond recall — conflicts, staleness, provenance and regression guards."""

from __future__ import annotations

import json
from pathlib import Path

import pytest

from butler_intelligence import cli
from butler_intelligence.application import Workspace
from butler_intelligence.application.approve_knowledge import approve
from butler_intelligence.application.evaluate_memory import evaluate_memory, memory_view
from butler_intelligence.application.normative_sync import sync_normative
from butler_intelligence.application.propose_knowledge import propose
from butler_intelligence.domain.evidence import Evidence, EvidenceKind
from butler_intelligence.domain.knowledge import KnowledgeKind
from butler_intelligence.domain.memory_eval import MemoryEvalCase, MemoryView
from butler_intelligence.evaluation.datasets import DatasetError, load_memory_dataset
from butler_intelligence.evaluation.memory_scoring import score_case, summarize
from conftest import make_candidate

REPO = Path(__file__).resolve().parents[2]
DATASET = REPO / "engineering-intelligence" / "evals" / "memory.jsonl"
ADR_DIR = "docs/engineering-intelligence/adr"


def _case(**overrides: object) -> MemoryEvalCase:
    fields: dict[str, object] = {"id": "c", "category": "retrieval", "query": "q"}
    fields.update(overrides)
    return MemoryEvalCase(**fields)  # type: ignore[arg-type]


def test_scoring_is_per_dimension() -> None:
    view = MemoryView(
        norms=("ADR-0011",),
        knowledge=("rule/a", "rule/b"),
        notes={"rule/b": ("contested: 1 record argues against it",)},
        provenance_ok={"rule/a": True, "rule/b": False},
    )
    result = score_case(
        _case(
            required=("ADR-0011", "rule/a", "rule/zzz"), forbidden=("ADR-0003",), warnings=(("rule/b", "contested"),)
        ),
        view,
    )
    assert result.scores == {
        "required_recall": pytest.approx(2 / 3),
        "forbidden_clean": 1.0,
        "conflict_detection": 1.0,
        "provenance_integrity": 0.5,
    }
    assert not result.passed and "rule/zzz" in result.missing
    stale = score_case(_case(forbidden=("rule/a",)), view)
    assert stale.scores["forbidden_clean"] == 0.0 and stale.shown_forbidden == ("rule/a",)


def test_summary_gates_on_thresholds_regressions_and_regression_cases() -> None:
    view = MemoryView(norms=(), knowledge=("rule/a",), notes={}, provenance_ok={"rule/a": True})
    good = score_case(_case(id="ok", required=("rule/a",)), view)
    guard = score_case(_case(id="guard", category="regression", forbidden=("rule/a",)), view)
    metrics, reasons = summarize([good], previous=None)
    assert metrics["case_pass_rate"] == 1.0 and reasons == []
    metrics, reasons = summarize([good, guard], previous={"case_pass_rate": 1.0})
    assert any("regression case guard" in r for r in reasons)
    assert any("forbidden_clean" in r for r in reasons) and any("dropped" in r for r in reasons)


def test_dataset_validation(tmp_path: Path) -> None:
    bad = tmp_path / "bad.jsonl"
    for line, message in [
        ('{"id": "x", "category": "nope", "query": "q", "required": ["a"]}', "category"),
        ('{"id": "x", "category": "conflict", "query": "q"}', "expectation"),
        ('{"id": "x", "category": "conflict", "query": "q", "warnings": {"k": 3}}', "warnings"),
        ('{"id": "x", "category": "conflict", "query": "q", "required": ["a"], "agent": 5}', "agent"),
    ]:
        bad.write_text(line + "\n")
        with pytest.raises(DatasetError, match=message):
            load_memory_dataset(bad)


def _seed(ws: Workspace, root: Path) -> None:
    adr = root / ADR_DIR
    adr.mkdir(parents=True)
    (adr / "0001-sqlite.md").write_text("# ADR-0001: Engineering memory in SQLite\n\n- **Status:** Superseded\n")
    (adr / "0002-postgres.md").write_text(
        "# ADR-0002: Engineering memory in PostgreSQL\n\n- **Status:** Accepted\n- **Supersedes:** ADR-0001\n"
    )
    sync_normative(ws, root)
    stale = make_candidate(
        key="pitfall/sqlite-locks",
        kind=KnowledgeKind.PITFALL,
        title="Engineering memory SQLite locks",
        body="Engineering memory SQLite file locks under parallel hooks.",
        evidence=(Evidence(EvidenceKind.DOC, f"{ADR_DIR}/0001-sqlite.md"),),
    )
    approve(ws, propose(ws, stale).id, "alex", "seen it")


def test_memory_view_reflects_authority_staleness_and_provenance(ws: Workspace, tmp_path: Path) -> None:
    _seed(ws, tmp_path / "proj")
    view = memory_view(ws, _case(query="engineering memory postgresql sqlite"))
    assert view.norms == ("ADR-0002",)  # the superseded ADR is never presented as guidance
    assert view.knowledge == ("pitfall/sqlite-locks",)
    assert any("ADR-0001, which is superseded" in n for n in view.notes["pitfall/sqlite-locks"])
    assert view.provenance_ok == {"pitfall/sqlite-locks": True}


def test_this_repositorys_memory_dataset_passes_on_its_own_norms(ws: Workspace) -> None:
    sync_normative(ws, REPO)
    report, reasons = evaluate_memory(ws, DATASET, persist=False)
    failed = {r.case_id: r.retrieved_keys for r in report.results if r.reciprocal_rank < 1.0}
    assert reasons == [] and failed == {}, failed  # every case passes, not just the averages
    assert {"conflict", "staleness", "provenance", "regression"} <= {
        json.loads(line)["category"] for line in DATASET.read_text().splitlines() if line.startswith("{")
    }


def test_eval_memory_command_persists_and_detects_regressions(
    ws_cli: Path, capsys: pytest.CaptureFixture[str], tmp_path: Path
) -> None:
    dataset = tmp_path / "mem.jsonl"
    dataset.write_text(
        '{"id": "pg", "category": "retrieval", "query": "engineering memory postgresql",'
        ' "required": ["ADR-0002"], "forbidden": ["ADR-0001"]}\n'
    )
    assert cli.main(["--json", "normative", "sync"]) == 0
    capsys.readouterr()
    assert cli.main(["--json", "eval-memory", str(dataset)]) == 0
    assert json.loads(capsys.readouterr().out)["metrics"]["required_recall"] == 1.0
    (ws_cli / ADR_DIR / "0002-postgres.md").write_text(
        "# ADR-0002: Engineering memory in PostgreSQL\n\n- **Status:** Deprecated\n"
    )
    cli.main(["--json", "normative", "sync"])
    capsys.readouterr()
    assert cli.main(["--json", "eval-memory", str(dataset)]) == cli.EXIT_GATE_FAILED
    out = json.loads(capsys.readouterr().out)
    assert out["failed_cases"] == ["pg"] and any("dropped" in r for r in out["reasons"])


@pytest.fixture
def ws_cli(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, pg_url: str) -> Path:
    root = tmp_path / "repo"
    adr = root / ADR_DIR
    adr.mkdir(parents=True)
    (adr / "0001-sqlite.md").write_text("# ADR-0001: Engineering memory in SQLite\n\n- **Status:** Superseded\n")
    (adr / "0002-postgres.md").write_text("# ADR-0002: Engineering memory in PostgreSQL\n\n- **Status:** Accepted\n")
    monkeypatch.setenv("CLAUDE_PROJECT_DIR", str(root))
    monkeypatch.setenv("BUTLER_INTEL_HOME", str(tmp_path / "intel"))
    monkeypatch.setenv("BUTLER_INTEL_DATABASE_URL", pg_url)
    return root
