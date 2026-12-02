"""CLI integration tests against a temp on-disk database."""

import json
from pathlib import Path

import pytest

from butler_intelligence import cli
from butler_intelligence.config import load_config


@pytest.fixture(autouse=True)
def isolated_home(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    monkeypatch.setenv("CLAUDE_PROJECT_DIR", str(tmp_path))
    monkeypatch.setenv("BUTLER_INTEL_HOME", str(tmp_path / "intel"))
    return tmp_path


def run_json(capsys: pytest.CaptureFixture[str], *argv: str) -> tuple[int, object]:
    code = cli.main(["--json", *argv])
    out = capsys.readouterr().out
    return code, json.loads(out) if out.strip() else None


PROPOSE = [
    "propose",
    "--key",
    "rule/bridge-socket",
    "--kind",
    "rule",
    "--title",
    "Bridge uses a 0600 unix socket",
    "--body",
    "butler-bridge must never open TCP ports; use bridge.sock with peer UID checks.",
    "--evidence",
    "doc:analysis/butler-bridge.md",
    "--scope",
    "core/macos/",
]


def test_full_review_flow(capsys: pytest.CaptureFixture[str], tmp_path: Path) -> None:
    code, init = run_json(capsys, "init")
    assert code == 0 and init["db"].endswith("intelligence.sqlite3")
    _, proposed = run_json(capsys, *PROPOSE)
    cid = proposed["candidate"]
    _, pending = run_json(capsys, "candidates", "--verbose")
    assert pending[0]["id"] == cid and "body" in pending[0]
    code, _ = run_json(capsys, "approve", cid, "--reviewer", "agent:bot", "--rationale", "self")
    assert code == cli.EXIT_ERROR
    _, approved = run_json(capsys, "approve", cid, "--reviewer", "alex", "--rationale", "matches spec")
    assert approved["version"] == 1
    _, hits = run_json(capsys, "retrieve", "bridge socket tcp", "--path", "core/macos/x.swift")
    assert hits[0]["key"] == "rule/bridge-socket"
    assert cli.main(["retrieve", "bridge socket", "--context"]) == 0
    assert "rule/bridge-socket v1" in capsys.readouterr().out
    _, sup = run_json(
        capsys,
        "supersede",
        "rule/bridge-socket",
        "--title",
        "Bridge socket v2",
        "--body",
        "Socket lives in Application Support with 0700 parent directory.",
        "--evidence",
        "human:review",
    )
    run_json(capsys, "approve", sup["candidate"], "--reviewer", "alex", "--rationale", "refined")
    _, hist = run_json(capsys, "knowledge", "--key", "rule/bridge-socket")
    assert [(h["v"], h["status"]) for h in hist] == [(1, "superseded"), (2, "active")]
    _, retired = run_json(capsys, "retire", "rule/bridge-socket", "--reviewer", "alex", "--rationale", "moved")
    assert retired["version"] == 2
    _, active = run_json(capsys, "knowledge", "--verbose")
    assert active == []


def test_reject_reflect_health_prune_eval(capsys: pytest.CaptureFixture[str], tmp_path: Path) -> None:
    _, proposed = run_json(capsys, *PROPOSE)
    _, rejected = run_json(capsys, "reject", proposed["candidate"], "--reviewer", "alex", "--rationale", "duplicate")
    assert rejected["verdict"] == "reject"
    _, all_c = run_json(capsys, "candidates", "--status", "all")
    assert all_c[0]["status"] == "rejected"
    _, refl = run_json(capsys, "reflect", "s-none")
    assert refl["events"] == 0
    _, health = run_json(capsys, "health")
    assert health["events"] == 0
    _, pruned = run_json(capsys, "prune", "--days", "1")
    assert pruned["deleted"] == 0
    ds = tmp_path / "ds.jsonl"
    ds.write_text(json.dumps({"id": "a", "query": "anything", "expected": ["rule/x"]}) + "\n")
    code, report = run_json(capsys, "eval", str(ds), "--no-persist")
    assert code == cli.EXIT_GATE_FAILED and report["passed"] is False
    assert cli.main(["eval", str(tmp_path / "missing.jsonl")]) == cli.EXIT_ERROR


def test_ingest_tests_and_git(capsys: pytest.CaptureFixture[str], tmp_path: Path, monkeypatch) -> None:
    junit = tmp_path / "r.xml"
    junit.write_text('<testsuite><testcase classname="a" name="b"/></testsuite>')
    _, res = run_json(capsys, "ingest-tests", str(junit), "--suite", "unit")
    assert res["status"] == "passed"
    monkeypatch.setattr(cli.git_events, "recent_commits", lambda root, limit: [])
    _, git = run_json(capsys, "ingest-git")
    assert git == {"captured": 0}
    assert cli.main(["candidates"]) == 0  # plain (non-JSON) output path
    assert cli.main(["init"]) == 0


def test_config_bounds(tmp_path: Path) -> None:
    cfg = load_config(
        env={
            "CLAUDE_PROJECT_DIR": str(tmp_path),
            "BUTLER_INTEL_TOP_K": "999",
            "BUTLER_INTEL_MAX_CONTEXT_CHARS": "abc",
            "BUTLER_INTEL_DISABLED": "1",
        }
    )
    assert cfg.top_k == 20 and cfg.max_context_chars == 2000 and cfg.enabled is False
    assert cfg.db_path == tmp_path.resolve() / ".butler-intelligence" / "intelligence.sqlite3"
    assert load_config(env={}, cwd=tmp_path).enabled is True
