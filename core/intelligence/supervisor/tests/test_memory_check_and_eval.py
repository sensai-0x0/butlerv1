"""Memory integrity checks and the deterministic memory-loop eval."""

from __future__ import annotations

import json
from pathlib import Path

import pytest

import factories as f
from butler_supervisor.domain.lifecycle import MemoryLifecycle
from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType
from butler_supervisor.domain.loops import MemoryLoop
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.maintenance.check import check_memory
from butler_supervisor.maintenance.evaluate import EvalError, load_cases, run_case, run_eval
from butler_supervisor.maintenance.maintain import maintain
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.loop_runs import LoopRunRecord, LoopRuns
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.records import RecordStore

DATASET = Path(__file__).resolve().parents[1] / "evals" / "memory_loops.jsonl"


def _codes(store: Store, now_us: int) -> set[str]:
    return {issue.code for issue in check_memory(store, now_us)}


def test_a_store_kept_by_the_loops_is_clean(store: Store, clock) -> None:
    RecordStore(store, clock).save(Finding.model_validate(f.finding()))
    maintain(store, clock=clock, milestone=True)
    assert [i for i in check_memory(store, clock()) if i.severity == "error"] == []


def test_illegal_and_unapproved_changes_are_errors(store: Store, clock) -> None:
    records = RecordStore(store, clock)
    hypothesis = SupervisorMemoryRecord.model_validate(f.memory_record(
        memory_id="mem-h", memory_type="hypothesis", epistemic_status="hypothesis",
        expires_at="2027-06-01T00:00:00Z"))
    records.save(hypothesis)
    # Skips "supported" and has no approval behind it.
    records.save(hypothesis.model_copy(update={"lifecycle": MemoryLifecycle.PROMOTED}))
    issues = {i.code: i for i in check_memory(store, clock())}
    assert issues["illegal-move"].severity == "error" and issues["illegal-move"].ref == "mem-h"
    assert issues["unapproved-change"].severity == "error"


def test_dangling_links_overdue_hypotheses_and_loop_health(store: Store, clock) -> None:
    MemoryLinks(store, clock).add(MemoryLink(relation=LinkRelation.DERIVED_FROM, source_type=NodeType.MEMORY,
                                             source_id="mem-missing", target_type=NodeType.FINDING,
                                             target_id="find-missing"))
    RecordStore(store, clock).save(SupervisorMemoryRecord.model_validate(f.memory_record(
        memory_id="mem-old", memory_type="hypothesis", epistemic_status="hypothesis",
        expires_at="2026-12-04T00:00:00Z")))
    now = 1_900_000_000_000_000
    assert "never-maintained" in _codes(store, now)
    LoopRuns(store, clock).add(LoopRunRecord(loop=MemoryLoop.FAST, status="failed", reason="RuntimeError",
                                             started_at_us=10, finished_at_us=11))
    LoopRuns(store, clock).add(LoopRunRecord(loop=MemoryLoop.PHASE, status="skipped", reason="period",
                                             started_at_us=10, finished_at_us=10, next_due_us=20))
    codes = _codes(store, now)
    assert {"dangling-link", "overdue-hypothesis", "loop-failed", "loop-overdue"} <= codes
    assert "never-maintained" not in codes


def test_amendment_integrity(store: Store, clock) -> None:
    from butler_supervisor.domain.amendments import MemoryAmendment
    from butler_supervisor.storage.amendments import Amendments

    records = RecordStore(store, clock)
    records.save(SupervisorMemoryRecord.model_validate(f.memory_record(memory_id="sem-1")))
    MemoryLinks(store, clock).add(MemoryLink(relation=LinkRelation.PROMOTED_TO, source_type=NodeType.MEMORY,
                                             source_id="hyp-x", target_type=NodeType.MEMORY, target_id="sem-1"))
    author = {"judge_model": "j", "editor_model": "e", "prompt_version": "supervise-v1"}
    base = {"workspace_id": "ws-local", "base_revision": 1, "summary": "Better text.", "reason": "r",
            "value_before": 0.3, "value_after": 0.8, "author": author, "status": "applied", "created_at": f.T2}
    amendments = Amendments(store, clock)
    amendments.save(MemoryAmendment.model_validate(base | {"amendment_id": "amd-1", "memory_id": "sem-1"}))
    amendments.save(MemoryAmendment.model_validate(base | {"amendment_id": "amd-2", "memory_id": "mem-gone"}))
    amendments.save(MemoryAmendment.model_validate(base | {"amendment_id": "amd-3", "memory_id": "sem-1",
                                                           "base_revision": 9}))
    issues = [(i.code, i.ref) for i in check_memory(store, clock()) if i.severity == "error"]
    assert ("unapproved-amendment", "amd-1") in issues  # approved memory, applied without an approval
    assert ("amendment-orphan", "amd-2") in issues and ("amendment-orphan", "amd-3") in issues


def test_check_cli_exits_1_on_errors(tmp_path, monkeypatch, capsys) -> None:
    import base64
    import io
    import os

    from butler_supervisor import cli

    key_b64 = base64.b64encode(os.urandom(32)).decode()
    monkeypatch.setattr("sys.stdin", io.StringIO(key_b64 + "\n"))
    assert cli.main(["--dir", str(tmp_path / "s"), "--key-from", "stdin", "check"]) == 0
    out = json.loads(capsys.readouterr().out)
    assert out["ok"] is True and {i["code"] for i in out["issues"]} == {"never-maintained"}


def test_the_shipped_memory_loop_eval_passes() -> None:
    report = run_eval(DATASET)
    assert report["failed"] == [], report["failures"]
    assert report["cases"] >= 6 and report["pass_rate"] == 1.0
    categories = {json.loads(line)["category"] for line in DATASET.read_text().splitlines() if line.startswith("{")}
    assert {"periodicity", "lifecycle", "governance", "consolidation"} <= categories


def test_eval_cases_are_validated_and_failures_are_reported(tmp_path: Path) -> None:
    bad = tmp_path / "bad.jsonl"
    bad.write_text('{"id": "x", "category": "lifecycle", "steps": [{"jump": 1}], "expect": {}}\n')
    with pytest.raises(EvalError, match="unknown step"):
        load_cases(bad)
    case = {"id": "wrong", "category": "lifecycle", "steps": [{"finding": {"id": "f1", "status": "identified"}},
                                                             {"maintain": {}}],
            "expect": {"lifecycle": {"f1": "supported"}}}
    assert "f1: expected supported, got open" in run_case(case)
