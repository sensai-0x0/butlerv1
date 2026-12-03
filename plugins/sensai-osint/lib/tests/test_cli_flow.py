"""End to end through the CLI as the logged-in admin: open → skill → decide → hold → graph → report → playbook →
watches, cycles, background, suggestions → tools → close and delete."""

from __future__ import annotations

import json
import subprocess
from pathlib import Path

import pytest

from conftest import Approver, MemoryKeyring, Secrets
from sensai_osint import cli
from sensai_osint.admin.auth import AdminAuth, email_digest
from sensai_osint.authn import SERVICE
from sensai_osint.engine import Engine
from sensai_osint.sandbox import SandboxRunner
from sensai_osint.store.repo import Store
from sensai_osint.tooling import inventory
from test_engine import registry

ALLOW = frozenset({email_digest("owner@example.test")})
CASE_TOML = """title = "Acme review"
subject_kind = "organisation"
purpose = "Vendor due diligence on Acme"
basis = "due_diligence"
evidence = "VR-12"
max_depth = 3
step_budget = 40
subjects = [{ type = "domain", value = "acme.example" }]
"""


@pytest.fixture
def run(store: Store, memory_keyring: MemoryKeyring, monkeypatch: pytest.MonkeyPatch,
        capsys: pytest.CaptureFixture):
    engine = Engine(store, SandboxRunner(), Approver(), Secrets(), registry=registry())
    monkeypatch.setattr("sensai_osint.admin.cli.AdminAuth.__init__.__defaults__", (ALLOW, store.clock))
    session = AdminAuth(store.db, ALLOW, store.clock).enrol("owner@example.test", "Correct-Horse-7", "Correct-Horse-7")
    memory_keyring.set_password(SERVICE, "admin.session", session.token)

    def invoke(*args: str, expect: int = 0) -> object:
        capsys.readouterr()
        assert cli.main(list(args), engine_factory=lambda: engine) == expect, capsys.readouterr()
        out = capsys.readouterr().out
        try:
            return json.loads(out)
        except json.JSONDecodeError:
            return out

    invoke.engine = engine  # type: ignore[attr-defined]
    return invoke


def test_full_investigation(run, tmp_path: Path, memory_keyring: MemoryKeyring) -> None:
    spec = tmp_path / "case.toml"
    spec.write_text(CASE_TOML)
    case_id = run("case", "open", str(spec))["case_id"]
    assert run("case", "list")[0]["case_id"] == case_id
    steps = run("skill", case_id, "osint-pivot", "--max-steps", "10")
    assert any(s["outcome"] == "ran" for s in steps)
    status = run("case", "status", case_id)
    assert status["pending_decisions"] == 1 and status["held_findings"] == 1
    pause = run("pauses", case_id)[0]
    run("decide", pause["pause_id"], "--allow", "--reason", "Staff accounts are in scope for the review")
    held = run("quarantine", case_id)[0]
    run("hold", held["quarantine_id"], "--discard", "--reason", "Not needed for the review")
    graph = run("graph", case_id)
    assert {"acme.example", "www.acme.example"} <= {e["value"] for e in graph["entities"]}
    assert any(e["relation"] == "subdomain_of" for e in graph["edges"])
    full = run("report", case_id)
    assert "Vendor due diligence" in full and "jane@acme.example" in full
    cloud = run("report", case_id, "--for-cloud")
    assert "Vendor due diligence" not in cloud and "jane@acme.example" not in cloud and "Withheld" in cloud
    out = tmp_path / "report.md"
    run("report", case_id, "--out", str(out))
    assert out.stat().st_mode & 0o777 == 0o600
    run("step", case_id, "crtsh", "domain:extra.acme.example")
    assert "extra.acme.example" in {e["value"] for e in run("graph", case_id)["entities"]}
    assert set(run("playbook", case_id, "attack-surface")) == {"osint-infrastructure", "osint-pivot"}
    run("playbook", case_id, "self-exposure", expect=2)  # wrong subject

    watch = run("admin", "watch", "add", case_id, "domain:acme.example", "--playbook", "organisation-profile")["watch"]
    assert run("admin", "watch", "list")[0]["auto"] is True
    run("admin", "watch", "mention", watch)
    assert run("admin", "due")[0]["reason"] == "first_collection"
    assert run("admin", "cycle", "--watch", watch)["watch_id"] == watch
    assert run("admin", "cycle") == {"cycles": []}  # just collected
    run("admin", "background", "enable")
    assert memory_keyring.get_password(SERVICE, "admin.background")
    assert run("admin", "background", "run") == {"cycles": []}
    run("admin", "background", "disable")
    assert run("admin", "background", "run", expect=3) is not None
    assert isinstance(run("admin", "suggest", case_id), list)
    assert run("admin", "whoami")["admin"].startswith("admin-")
    run("case", "close", case_id)
    run("skill", case_id, "osint-pivot", expect=2)  # closed
    run("case", "delete", case_id)
    assert run("case", "list") == []
    run("admin", "logout")
    run("case", "list", expect=3)


def test_unknown_things_fail_cleanly(run) -> None:
    assert run("case", "status", "case-missing", expect=2)["ok"] is False
    assert run("skill", "case-missing", "osint-nope", expect=2)["ok"] is False


def test_tools_inventory_and_install(run, monkeypatch: pytest.MonkeyPatch) -> None:
    from sensai_osint.adapters import default_registry
    from sensai_osint.tooling import install

    statuses = {s.name: s for s in inventory(default_registry(), which=lambda name: None)}
    assert statuses["crtsh"].installed and not statuses["subfinder"].installed
    assert statuses["subfinder"].install_command == ["brew", "install", "subfinder"]
    calls = []
    fake = lambda command, **kw: calls.append(command) or subprocess.CompletedProcess(command, 0, "", "")  # noqa: E731
    monkeypatch.setattr("shutil.which", lambda name, *a, **k: f"/usr/local/bin/{name}")
    assert install("subfinder", default_registry(), Approver(), run=fake) == "local_authentication:test"
    assert calls == [["brew", "install", "subfinder"]]
    with pytest.raises(PermissionError):
        install("subfinder", default_registry(), Approver(None), run=fake)
    with pytest.raises(ValueError):
        install("crtsh", default_registry(), Approver(), run=fake)
    assert run("playbooks")["attack-surface"]["stages"] == ["osint-infrastructure", "osint-pivot"]
