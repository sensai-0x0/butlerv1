"""CLI integration tests against a fresh PostgreSQL database per test."""

import json
from pathlib import Path

import pytest

from butler_intelligence import cli
from butler_intelligence.config import load_config


@pytest.fixture(autouse=True)
def isolated_home(tmp_path: Path, monkeypatch: pytest.MonkeyPatch, request: pytest.FixtureRequest) -> Path:
    monkeypatch.setenv("CLAUDE_PROJECT_DIR", str(tmp_path))
    monkeypatch.setenv("BUTLER_INTEL_HOME", str(tmp_path / "intel"))
    monkeypatch.setattr(cli.getpass, "getuser", lambda: "alex")
    if request.node.get_closest_marker("no_database") is None:
        monkeypatch.setenv("BUTLER_INTEL_DATABASE_URL", request.getfixturevalue("pg_url"))
    else:
        monkeypatch.delenv("BUTLER_INTEL_DATABASE_URL", raising=False)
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
    assert code == 0 and init["backend"] == "postgres" and "@" in init["database"]
    assert len(init["migrations"]) >= 2 and init["snapshot_items"] == 0
    _, proposed = run_json(capsys, *PROPOSE)
    cid = proposed["candidate"]
    _, pending = run_json(capsys, "candidates", "--verbose")
    assert pending[0]["id"] == cid and "body" in pending[0]
    _, approved = run_json(capsys, "approve", cid, "--rationale", "matches spec")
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
    run_json(capsys, "approve", sup["candidate"], "--rationale", "refined")
    _, hist = run_json(capsys, "knowledge", "--key", "rule/bridge-socket")
    assert [(h["v"], h["status"]) for h in hist] == [(1, "superseded"), (2, "active")]
    _, retired = run_json(capsys, "retire", "rule/bridge-socket", "--rationale", "moved")
    assert retired["version"] == 2
    _, active = run_json(capsys, "knowledge", "--verbose")
    assert active == []


def test_reject_reflect_health_prune_eval(capsys: pytest.CaptureFixture[str], tmp_path: Path) -> None:
    _, proposed = run_json(capsys, *PROPOSE)
    _, rejected = run_json(capsys, "reject", proposed["candidate"], "--rationale", "duplicate")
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
    home = tmp_path.resolve() / ".butler-intelligence"
    assert cfg.snapshot_path == home / "knowledge-snapshot.json" and cfg.journal_dir == home / "journal"
    assert cfg.legacy_sqlite_path == home / "intelligence.sqlite3" and not cfg.has_database
    assert load_config(env={}, cwd=tmp_path).enabled is True


@pytest.mark.no_database
def test_missing_database_is_a_clear_error(capsys: pytest.CaptureFixture[str]) -> None:
    assert cli.main(["candidates"]) == cli.EXIT_ERROR
    assert "BUTLER_INTEL_DATABASE_URL is not set" in capsys.readouterr().err


def test_memory_flush_snapshot_and_import(capsys: pytest.CaptureFixture[str], tmp_path: Path) -> None:
    from butler_intelligence.storage.snapshot import load_snapshot

    _, proposed = run_json(capsys, *PROPOSE)
    run_json(capsys, "approve", proposed["candidate"], "--rationale", "matches spec")
    snapshot = load_snapshot(tmp_path / "intel" / "knowledge-snapshot.json")
    assert [i.key for i in snapshot.items] == ["rule/bridge-socket"]  # refreshed after approve
    _, memory = run_json(capsys, "memory")
    assert memory["tiers"]["knowledge"] == {"active": 1} and memory["tiers"]["working"]["journals"] == 0
    _, flushed = run_json(capsys, "flush")
    assert flushed["sessions"] == 0 and flushed["snapshot_items"] == 1
    _, snap = run_json(capsys, "snapshot")
    assert snap["items"] == 1
    code, _ = run_json(capsys, "import-sqlite", str(tmp_path / "absent.sqlite3"))
    assert code == cli.EXIT_ERROR


def test_database_refusals_are_reported_without_row_detail(capsys: pytest.CaptureFixture[str]) -> None:
    import psycopg

    from butler_intelligence.config import load_config as cfg

    _, proposed = run_json(capsys, *PROPOSE)
    with psycopg.connect(cfg().database_url, autocommit=True) as conn:
        conn.execute("UPDATE butler_intel.hypotheses SET status = 'rejected' WHERE id = %s", (proposed["candidate"],))
    # The application sees a non-pending candidate and refuses before the database has to.
    code = cli.main(["approve", proposed["candidate"], "--rationale", "too late"])
    assert code == cli.EXIT_ERROR and "already rejected" in capsys.readouterr().err
    err = cli._database_error(psycopg.errors.CheckViolation("boom"))
    assert err.startswith("database")


def test_reviewer_is_always_the_os_account(capsys: pytest.CaptureFixture[str]) -> None:
    _, proposed = run_json(capsys, *PROPOSE)
    run_json(capsys, "approve", proposed["candidate"], "--rationale", "matches spec")
    _, items = run_json(capsys, "knowledge", "--verbose")
    assert items[0]["approved_by"] == "alex"


def test_reviewer_cannot_be_named_on_the_command_line(capsys: pytest.CaptureFixture[str]) -> None:
    _, proposed = run_json(capsys, *PROPOSE)
    with pytest.raises(SystemExit):
        cli.main(["approve", proposed["candidate"], "--reviewer", "alex", "--rationale", "spoofed"])


def test_an_agent_os_account_is_refused(capsys: pytest.CaptureFixture[str], monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(cli.getpass, "getuser", lambda: "claude")
    _, proposed = run_json(capsys, *PROPOSE)
    code, _ = run_json(capsys, "approve", proposed["candidate"], "--rationale", "self approval")
    assert code == cli.EXIT_ERROR


def test_phase_loop_commands(capsys: pytest.CaptureFixture[str]) -> None:
    code, review = run_json(capsys, "consolidate", "--phase", "M3", "--by", "alex", "--verbose")
    assert code == 0 and review["phase"] == "M3" and review["by"] == "alex"
    assert review["metrics"]["sessions"] == 0.0 and review["candidates"] == []
    _, reviews = run_json(capsys, "phase-reviews", "--phase", "M3")
    assert [r["id"] for r in reviews] == [review["id"]]
    _, memory = run_json(capsys, "memory")
    assert set(memory["loops"]) == {"fast", "session", "phase"} and memory["tiers"]["phase"] == {"reviews": 1}
    code, _ = run_json(capsys, "consolidate", "--phase", "not a phase")
    assert code == cli.EXIT_ERROR
    code, _ = run_json(capsys, "consolidate", "--phase", "M4", "--since", "2999-01-01T00:00:00+00:00")
    assert code == cli.EXIT_ERROR


def test_hypothesis_commands(capsys: pytest.CaptureFixture[str]) -> None:
    _, proposed = run_json(capsys, *PROPOSE)
    cid = proposed["candidate"]
    _, started = run_json(capsys, "hypothesis", "investigate", cid, "--method", "Grep for TCP listeners in the host.")
    assert started["status"] == "investigating"
    _, queue = run_json(capsys, "candidates")
    assert [c["status"] for c in queue] == ["investigating"]  # the default queue is everything undecided
    run_json(capsys, "hypothesis", "result", cid, "--text", "No TCP listeners found.")
    _, attached = run_json(capsys, "hypothesis", "evidence", cid, "--ref", "exp_missing")
    assert attached["added"] is False
    _, supported = run_json(capsys, "hypothesis", "support", cid, "--reason", "Grep agrees with the rule.")
    assert supported["status"] == "supported"
    _, notes = run_json(capsys, "hypothesis", "notes", cid)
    assert [n["kind"] for n in notes] == ["status", "result", "status"] and notes[0]["by"] == "agent:cli"
    code, _ = run_json(capsys, "hypothesis", "refute", cid, "--reason", "too late now")
    assert code == cli.EXIT_ERROR  # supported -> refuted needs a new investigation first


def test_export_ocel_command(capsys: pytest.CaptureFixture[str], tmp_path: Path) -> None:
    run_json(capsys, *PROPOSE)
    code, result = run_json(capsys, "export-ocel", str(tmp_path / "out" / "log.ocel.sqlite"))
    assert code == 0 and result["counts"]["event"] == 0  # no episodes yet: a valid, empty log
    assert (tmp_path / "out" / "log.ocel.sqlite").is_file()


def test_normative_commands(capsys: pytest.CaptureFixture[str], tmp_path: Path) -> None:
    adr = tmp_path / "docs" / "engineering-intelligence" / "adr"
    adr.mkdir(parents=True)
    (adr / "0001-postgres.md").write_text("# ADR-0001: Use PostgreSQL\n\n- **Status:** Accepted (alex, 2026-12-01)\n")
    _, init = run_json(capsys, "init")
    assert init["normative"]["added"] == 1
    _, synced = run_json(capsys, "normative", "sync")
    assert synced["unchanged"] == 1 and synced["warnings"] == []
    _, listed = run_json(capsys, "normative", "list")
    assert listed == [
        {"id": "adr:0001-postgres", "kind": "adr", "number": 1, "title": "Use PostgreSQL", "status": "accepted"}
    ]


def test_agent_memory_from_the_command_line(capsys: pytest.CaptureFixture[str]) -> None:
    pitfall = [
        "propose",
        "--key",
        "pitfall/swiftpm-cache",
        "--kind",
        "pitfall",
        "--title",
        "SwiftPM cache goes stale",
        "--body",
        "Run swift package clean when generated tokens go missing after a branch switch.",
        "--evidence",
        "commit:abc123",
        "--agent",
        "macos-engineer",
    ]
    _, proposed = run_json(capsys, *pitfall)
    run_json(capsys, "approve", proposed["candidate"], "--rationale", "seen twice")
    _, shared = run_json(capsys, "retrieve", "swiftpm cache generated tokens")
    _, mine = run_json(capsys, "retrieve", "swiftpm cache generated tokens", "--agent", "macos-engineer")
    assert (
        shared == [] and [h["key"] for h in mine] == ["pitfall/swiftpm-cache"] and mine[0]["agent"] == "macos-engineer"
    )
    assert cli.main(["retrieve", "swiftpm cache", "--context", "--agent", "macos-engineer"]) == 0
    assert "pitfall/swiftpm-cache v1" in capsys.readouterr().out
