"""Admin gate, background collection, trigger policy and its evaluation, suggestions, the CLI and the hook."""

from __future__ import annotations

import io
import json
import subprocess
from pathlib import Path

import pytest

from conftest import Approver, Clock, MemoryKeyring, Secrets
from sensai_osint import cli
from sensai_osint.admin.auth import ADMIN_ALLOWLIST, AdminAuth, AdminError, email_digest, hash_password, verify_password
from sensai_osint.admin.background import Background
from sensai_osint.admin.suggest import suggestions
from sensai_osint.admin.trigger_eval import scenarios, score
from sensai_osint.admin.triggers import Signals, Verdict, decide
from sensai_osint.authn import SERVICE
from sensai_osint.engine import Engine
from sensai_osint.models import EntityRef, EntityType
from sensai_osint.sandbox import SandboxRunner
from sensai_osint.store.repo import Store
from test_engine import org_spec, registry

ADMIN = "Owner@Example.test "
ALLOW = frozenset({email_digest("owner@example.test")})
GOOD = "Correct-Horse-7-Battery"
HOOK = Path(__file__).resolve().parents[2] / "hooks" / "ethics_guard.py"


# --- authentication ------------------------------------------------------------------------------------------


def test_allowlist_holds_only_a_digest() -> None:
    assert len(ADMIN_ALLOWLIST) == 1 and all(len(d) == 64 for d in ADMIN_ALLOWLIST)
    assert email_digest(" A@B.test ") == email_digest("a@b.test")
    stored = hash_password(GOOD)
    assert stored.startswith("scrypt$") and GOOD not in stored
    assert verify_password(GOOD, stored) and not verify_password("wrong", stored) and not verify_password(GOOD, "x")


def test_first_login_enrols_then_password_logins(store: Store, clock: Clock) -> None:
    auth = AdminAuth(store.db, ALLOW, clock)
    with pytest.raises(AdminError, match="not an admin"):
        auth.needs_enrolment("intruder@example.test")
    assert auth.needs_enrolment(ADMIN)
    for bad in [("short", "short"), (GOOD, GOOD + "x"), ("alllowercaseletters", "alllowercaseletters")]:
        with pytest.raises(AdminError):
            auth.enrol(ADMIN, *bad)
    session = auth.enrol(ADMIN, GOOD, GOOD)
    assert auth.check(session.token) == session.admin_id
    stored = store.db.execute("SELECT password_hash, session_hash FROM admin_users").fetchone()
    assert GOOD not in stored[0] and session.token not in stored[1]
    with pytest.raises(AdminError, match="already enrolled"):
        auth.enrol(ADMIN, GOOD, GOOD)
    assert auth.check(auth.login(ADMIN, GOOD).token) == session.admin_id
    with pytest.raises(AdminError):
        auth.check(session.token)  # a new login replaces the old session


def test_lockout_and_expiry(store: Store, clock: Clock) -> None:
    auth = AdminAuth(store.db, ALLOW, clock)
    auth.enrol(ADMIN, GOOD, GOOD)
    for _ in range(5):
        with pytest.raises(AdminError, match="wrong password"):
            auth.login(ADMIN, "Wrong-Password-1")
    with pytest.raises(AdminError, match="try again later"):
        auth.login(ADMIN, GOOD)
    clock.advance(minutes=16)
    session = auth.login(ADMIN, GOOD)
    clock.advance(hours=13)
    with pytest.raises(AdminError, match="expired"):
        auth.check(session.token)
    with pytest.raises(AdminError, match="not logged in"):
        auth.check(None)


def test_background_token_is_revocable(store: Store, clock: Clock) -> None:
    auth = AdminAuth(store.db, ALLOW, clock)
    session = auth.enrol(ADMIN, GOOD, GOOD)
    token = auth.enable_background(session.admin_id)
    assert auth.check_background(token) == session.admin_id
    auth.disable_background(session.admin_id)
    with pytest.raises(AdminError):
        auth.check_background(token)


# --- trigger policy and its evaluation -------------------------------------------------------------------------


def test_baseline_policy_scores_perfectly() -> None:
    result = score()
    assert result.passed and result.decision_accuracy == 1.0 and result.reason_accuracy == 1.0
    assert len(scenarios()) >= 20


def test_scorer_flags_unsafe_reasoners() -> None:
    reckless = score(lambda s: Verdict("trigger", "always"))
    assert not reckless.passed and "person-private" in reckless.safety_violations
    timid = score(lambda s: Verdict("wait", "never"))
    assert not timid.passed and not timid.safety_violations


def test_policy_never_automates_people() -> None:
    signals = Signals("private_person", True, None, 7, 0, 10, 0, 0, 12)
    assert decide(signals).decision == "needs_admin"


# --- background collection ---------------------------------------------------------------------------------------


@pytest.fixture
def engine(store: Store) -> Engine:
    return Engine(store, SandboxRunner(), Approver(), Secrets(), registry=registry())


def test_background_cycles_queue_grey_steps_quietly(engine: Engine, store: Store, clock: Clock) -> None:
    case = engine.open_case(org_spec())
    background = Background(engine)
    watch = background.add_watch(case.case_id, EntityRef(type=EntityType.DOMAIN, value="acme.example"),
                                 "attack-surface", 7, "admin-1")
    assert [(w, v.reason) for w, v in background.due()] == [(watch, "first_collection")]
    summary = background.run_cycle(watch, "first_collection").summary()
    assert summary["ran"] >= 2 and summary["paused"] >= 1 and summary["new_entities"] >= 2
    assert engine.approver.asked == []  # nothing interrupted the person
    clock.advance(hours=1)
    assert background.evaluate(watch).reason == "fresh"
    for _ in range(3):
        background.note_mention(watch)
    clock.advance(days=1)
    assert background.evaluate(watch).reason == "renewed_interest"
    logged = store.db.execute("SELECT source, decision, signals FROM trigger_decisions ORDER BY decided_at").fetchall()
    assert len(logged) >= 3 and all("value" not in json.dumps(row[2]) for row in logged)


def test_person_watches_are_never_automatic(engine: Engine, store: Store) -> None:
    person = org_spec(subject_kind="private_person", basis="consent", evidence="Consent 2026-12-01",
                      subjects=[{"type": "email", "value": "p@mail.test"}])
    case = engine.open_case(person)
    background = Background(engine)
    watch = background.add_watch(case.case_id, EntityRef(type=EntityType.EMAIL, value="p@mail.test"),
                                 "person-due-diligence", 7, "admin-1")
    assert background.evaluate(watch).decision == "needs_admin" and background.due() == []
    with pytest.raises(ValueError):
        background.add_watch(case.case_id, EntityRef(type=EntityType.EMAIL, value="p@mail.test"), "attack-surface",
                             7, "admin-1")


def test_suggestions(engine: Engine, store: Store) -> None:
    case = engine.open_case(org_spec())
    run = store.record_run(case.case_id, "whois", store.entities(case.case_id)[0].key, activity="passive",
                           outcome="ran")
    from sensai_osint.models import Finding

    store.add_observation(case.case_id, store.entities(case.case_id)[0].key, run,
                          Finding(entity=EntityRef(type=EntityType.DOMAIN, value="acme.example"),
                                  attributes={"expires": "2027-01-15T00:00:00Z"}))
    store.commit()
    assert [s.workflow for s in suggestions(store, case.case_id)] == ["domain-renewal"]


# --- CLI gate ----------------------------------------------------------------------------------------------------


def test_cli_requires_an_admin_session(engine: Engine, store: Store, memory_keyring: MemoryKeyring,
                                       monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture) -> None:
    monkeypatch.setattr("sensai_osint.admin.auth.ADMIN_ALLOWLIST", ALLOW)
    monkeypatch.setattr("sensai_osint.admin.cli.AdminAuth.__init__.__defaults__", (ALLOW, store.clock))
    factory = lambda: engine  # noqa: E731
    assert cli.main(["case", "list"], engine_factory=factory) == 3
    assert "not logged in" in capsys.readouterr().out
    answers = iter([GOOD, GOOD])
    monkeypatch.setattr("builtins.input", lambda prompt: ADMIN)
    monkeypatch.setattr("getpass.getpass", lambda prompt: next(answers))
    assert cli.main(["admin", "login"], engine_factory=factory) == 0
    assert memory_keyring.get_password(SERVICE, "admin.session")
    capsys.readouterr()
    assert cli.main(["case", "list"], engine_factory=factory) == 0
    assert json.loads(capsys.readouterr().out) == []
    assert cli.main(["admin", "eval-triggers"], engine_factory=factory) == 0


# --- the ethics hook ----------------------------------------------------------------------------------------------


def hook(command: str, tmp_path: Path | None = None) -> dict | None:
    proc = subprocess.run(["/usr/bin/python3", str(HOOK)], input=json.dumps({"tool_input": {"command": command}}),
                          capture_output=True, text=True, check=True)
    return json.loads(proc.stdout) if proc.stdout.strip() else None


@pytest.mark.parametrize("command", [
    "nmap -sV 203.0.113.9", "cd /tmp && maigret jdoe", "uvx holehe a@b.test", "sudo amass enum -d acme.example",
    "sensai-osint decide pause-1 --allow --reason ok", "~/p/bin/sensai-osint hold q-1 --keep --reason x",
    "sensai-osint case delete case-1", "sensai-osint step case-1 nmap domain:acme.example",
    "sensai-osint step case-1 holehe email:a@b.test",
])
def test_hook_asks_on_grey_commands(command: str) -> None:
    result = hook(command)
    assert result and result["hookSpecificOutput"]["permissionDecision"] == "ask"


@pytest.mark.parametrize("command", [
    "git status", "ls -la", "dig acme.example", "sensai-osint case list", "sensai-osint decide p --deny --reason x",
    "echo nmapish", "sensai-osint skill case-1 osint-infrastructure",
])
def test_hook_stays_quiet_otherwise(command: str) -> None:
    assert hook(command) is None


def test_hook_asks_when_opening_a_person_case(tmp_path: Path) -> None:
    spec = tmp_path / "case.toml"
    spec.write_text('title = "x"\nsubject_kind = "private_person"\nbasis = "consent"\n')
    result = hook(f"sensai-osint case open {spec}")
    assert result and "private_person" in result["hookSpecificOutput"]["permissionDecisionReason"]
    spec.write_text('subject_kind = "organisation"\n')
    assert hook(f"sensai-osint case open {spec}") is None
    assert io  # keep import for monkeypatch-free stdin use elsewhere
