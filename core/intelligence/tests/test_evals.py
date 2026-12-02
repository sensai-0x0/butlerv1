"""Product eval runner (P7.2, P7.3): suites, thresholds, regression detection, CLI exit codes."""

from __future__ import annotations

import json
import shutil
from pathlib import Path

import pytest

from butler_runtime.evals import EVALS_DIR, FAKE_SUITES, SuiteResult, check, main, run


async def test_fake_suites_pass_on_the_shipped_datasets(tmp_path: Path) -> None:
    results, problems = await run(list(FAKE_SUITES), EVALS_DIR, tmp_path / "history.jsonl")
    assert problems == []
    assert {r.suite: r.score for r in results} == {"routing": 1.0, "context": 1.0, "approval": 1.0}
    assert len((tmp_path / "history.jsonl").read_text().splitlines()) == 3


def test_threshold_and_regression_checks() -> None:
    thresholds = {"routing": 0.9}
    assert check(SuiteResult("routing", 0.95, 20, ()), thresholds, []) == []
    assert "below threshold" in check(SuiteResult("routing", 0.8, 20, ("a",)), thresholds, [])[0]
    history = [{"suite": "routing", "score": 1.0}]
    assert "regressed" in check(SuiteResult("routing", 0.92, 20, ("a",)), thresholds, history)[0]
    assert check(SuiteResult("routing", 0.97, 20, ()), thresholds, history) == []


def test_cli_fails_when_a_dataset_case_breaks(tmp_path: Path) -> None:
    evals = tmp_path / "evals"
    shutil.copytree(EVALS_DIR, evals, ignore=shutil.ignore_patterns("results"))
    assert main(["--evals-dir", str(evals), "--no-history"]) == 0
    routing = evals / "routing.jsonl"
    rows = [json.loads(line) for line in routing.read_text().splitlines()]
    for row in rows[:5]:
        row["expected"] = "deep" if row["expected"] != "deep" else "fast"  # deliberately wrong labels
    routing.write_text("".join(json.dumps(r) + "\n" for r in rows))
    assert main(["--evals-dir", str(evals), "--no-history", "--suite", "routing", "--json"]) == 2


def test_cloud_suites_need_the_cloud_provider() -> None:
    with pytest.raises(SystemExit):
        main(["--suite", "intent"])
