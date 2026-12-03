"""The engine against a real PostgreSQL cluster, with scripted in-process tools (no network)."""

from __future__ import annotations

import os
from pathlib import Path

import pytest

from conftest import Approver, Secrets
from sensai_osint.adapters.base import InstallRecipe, ToolSpec
from sensai_osint.cases import CaseSpec
from sensai_osint.engine import Engine
from sensai_osint.models import (
    Activity,
    DataCategory,
    EntityRef,
    EntityType,
    Finding,
    Link,
    ParseResult,
)
from sensai_osint.sandbox import SandboxRunner, private_workdir
from sensai_osint.store.repo import Store

D, E, ACC = EntityType.DOMAIN, EntityType.EMAIL, EntityType.ACCOUNT


def ref(kind: EntityType, value: str) -> EntityRef:
    return EntityRef(type=kind, value=value)


class Scripted:
    """An in-process tool whose output is scripted per input value."""

    def __init__(self, name: str, consumes: set[EntityType], activity: Activity, script: dict[str, ParseResult],
                 reveals: frozenset[DataCategory] = frozenset({DataCategory.INFRASTRUCTURE})) -> None:
        self.spec = ToolSpec(name, None, activity, frozenset(consumes), frozenset(), reveals, InstallRecipe("http"),
                             priority=10 if activity is Activity.PASSIVE else 90)
        self.script = script
        self.calls: list[str] = []

    def fetch(self, entity: EntityRef, secret: str | None) -> ParseResult:
        self.calls.append(entity.value)
        return self.script.get(entity.value, ParseResult())


def registry() -> dict[str, Scripted]:
    root = ref(D, "acme.example")
    www, jane = ref(D, "www.acme.example"), ref(E, "jane@acme.example")
    crtsh = Scripted("crtsh", {D}, Activity.PASSIVE, {
        "acme.example": ParseResult(
            findings=(Finding(entity=root, attributes={"certificates": 3}),
                      Finding(entity=jane, categories=frozenset({DataCategory.PROFESSIONAL_CONTACT})),
                      Finding(entity=ref(EntityType.PERSON, "Jane Doe"), attributes={"bio": "diagnosed with flu"}),
                      Finding(entity=ref(EntityType.ORGANISATION, "Acme HQ"), attributes={"at": "1 High Street"})),
            links=(Link(source=www, target=root, relation="subdomain_of"),
                   Link(source=jane, target=root, relation="address_at"),
                   Link(source=root, target=ref(EntityType.PERSON, "Jane Doe"), relation="mentions"))),
        "www.acme.example": ParseResult(links=(Link(source=ref(D, "api.www.acme.example"), target=www,
                                                    relation="subdomain_of"),)),
    })
    holehe = Scripted("holehe", {E}, Activity.PASSIVE, {
        "jane@acme.example": ParseResult(findings=(Finding(entity=ref(ACC, "github.com:https://github.com/jane"),
                                                           categories=frozenset({DataCategory.ONLINE_PRESENCE})),),
                                         links=(Link(source=jane, target=ref(ACC, "github.com:https://github.com/jane"),
                                                     relation="has_account"),))},
        reveals=frozenset({DataCategory.ONLINE_PRESENCE}))
    nmap = Scripted("nmap", {D}, Activity.ACTIVE, {})
    return {"crtsh": crtsh, "holehe": holehe, "nmap": nmap}


def org_spec(**changes: object) -> CaseSpec:
    base = {"title": "Acme", "subject_kind": "organisation", "subjects": [{"type": "domain", "value": "acme.example"}],
            "purpose": "Vendor due diligence on Acme", "basis": "due_diligence", "evidence": "VR-12",
            "max_depth": 3, "step_budget": 30}
    return CaseSpec.model_validate(base | changes)


@pytest.fixture
def approver() -> Approver:
    return Approver()


@pytest.fixture
def engine(store: Store, approver: Approver) -> Engine:
    return Engine(store, SandboxRunner(), approver, Secrets(), registry=registry())


def test_compounding_with_pauses_drops_and_holds(engine: Engine, store: Store) -> None:
    case = engine.open_case(org_spec())
    outcomes = engine.pivot(case.case_id, max_steps=20)
    by_entity = {(o.tool, o.entity, o.outcome) for o in outcomes}
    assert ("crtsh", "acme.example", "ran") in by_entity and ("crtsh", "www.acme.example", "ran") in by_entity
    entities = {e.ref.value: e.depth for e in store.entities(case.case_id)}
    assert entities["acme.example"] == 0 and entities["www.acme.example"] == 1
    assert entities["api.www.acme.example"] == 2  # each finding fed the next step
    assert "Jane Doe" not in entities  # special-category finding dropped, and its link with it
    paused = [o for o in outcomes if o.outcome == "paused"]
    assert [o.tool for o in paused] == ["holehe"]  # organisation → person pivot waits for a decision
    assert any(o.tool == "nmap" and o.outcome == "denied" for o in outcomes)  # active, no scope
    assert len(store.quarantined(case.case_id)) == 1  # the street address is held back
    crtsh_runs = [r for r in store.runs(case.case_id) if r["tool"] == "crtsh" and r["outcome"] == "ran"]
    assert len(crtsh_runs) == 3 and sum(r["dropped"] for r in crtsh_runs) == 1  # root, www, api.www (depth < 3)
    assert engine.pivot(case.case_id) == []  # nothing left to do without a decision


def test_decisions_need_the_person(engine: Engine, store: Store, approver: Approver) -> None:
    case = engine.open_case(org_spec())
    engine.pivot(case.case_id)
    pause = store.pauses(case.case_id)[0]
    with pytest.raises(ValueError):
        engine.decide(pause["pause_id"], allow=True, reason="ok")
    approver.answer = None
    with pytest.raises(PermissionError):
        engine.decide(pause["pause_id"], allow=True, reason="Due diligence covers staff accounts")
    approver.answer = "local_authentication:biometry"
    engine.decide(pause["pause_id"], allow=True, reason="Due diligence covers staff accounts")
    outcomes = engine.pivot(case.case_id)
    assert [(o.tool, o.outcome) for o in outcomes] == [("holehe", "ran")]
    assert any(e.ref.type is ACC for e in store.entities(case.case_id))


def test_person_cases_need_confirmation_and_values_are_sealed(engine: Engine, store: Store,
                                                               approver: Approver) -> None:
    person = org_spec(subject_kind="private_person", basis="consent", evidence="Signed consent form 2026-12-01",
                      subjects=[{"type": "email", "value": "subject@mail.test"}])
    approver.answer = None
    with pytest.raises(PermissionError):
        engine.open_case(person)
    approver.answer = "local_authentication:biometry"
    case = engine.open_case(person)
    assert case.authentication == "local_authentication:biometry"
    raw = store.db.execute("SELECT value_plain, value_sealed FROM entities WHERE case_id = %s",
                           (case.case_id,)).fetchone()
    assert raw[0] is None and b"subject@mail.test" not in bytes(raw[1])
    assert store.entities(case.case_id)[0].ref.value == "subject@mail.test"
    spec_blob = store.db.execute("SELECT spec_sealed FROM cases WHERE case_id = %s", (case.case_id,)).fetchone()[0]
    assert b"consent form" not in bytes(spec_blob)


def test_scope_allows_active_after_approval(engine: Engine, store: Store) -> None:
    case = engine.open_case(org_spec(scope={"domains": ["acme.example"], "authorisation": "SOW-7"}))
    root = store.entities(case.case_id)[0]
    paused = engine.run_step(case.case_id, "nmap", root)
    assert paused.outcome == "paused"
    engine.decide(paused.pause_id, allow=True, reason="Inside SOW-7 test window")
    assert engine.run_step(case.case_id, "nmap", root).outcome == "ran"


def test_budget_and_closed_cases(engine: Engine, store: Store) -> None:
    case = engine.open_case(org_spec(step_budget=1))
    outcomes = engine.pivot(case.case_id)
    assert outcomes[-1].detail == "the case's step budget is used up"
    store.close_case(case.case_id)
    with pytest.raises(PermissionError):
        engine.run_step(case.case_id, "crtsh", store.entities(case.case_id)[0])


def test_held_findings_are_the_persons_call(engine: Engine, store: Store) -> None:
    case = engine.open_case(org_spec())
    engine.pivot(case.case_id)
    held = store.quarantined(case.case_id)[0]
    engine.resolve_quarantine(held["quarantine_id"], keep=True, reason="Head office address is public")
    assert "Acme HQ" in {e.ref.value for e in store.entities(case.case_id)}
    assert store.quarantined(case.case_id) == []


def test_delete_removes_everything_but_the_audit(engine: Engine, store: Store) -> None:
    case = engine.open_case(org_spec())
    engine.pivot(case.case_id)
    engine.delete_case(case.case_id)
    assert store.entities(case.case_id) == [] and store.cases() == []
    ok, entries = store.verify_audit()
    assert ok and entries >= 3
    with pytest.raises(Exception, match="append-only"):
        store.db.execute("DELETE FROM audit")
    store.db.rollback()


def test_missing_binary_is_reported(store: Store, approver: Approver) -> None:
    from sensai_osint.adapters.infrastructure import Subfinder

    engine = Engine(store, SandboxRunner(), approver, Secrets(), registry={"subfinder": Subfinder()},
                    which=lambda name: None)
    case = engine.open_case(org_spec())
    outcome = engine.run_step(case.case_id, "subfinder", store.entities(case.case_id)[0])
    assert outcome.outcome == "missing_tool" and "tools install subfinder" in outcome.detail


@pytest.mark.skipif(not Path("/usr/bin/sandbox-exec").exists(), reason="macOS Seatbelt not available")
def test_sandbox_confines_writes(tmp_path: Path) -> None:
    runner, workdir = SandboxRunner(), private_workdir()
    inside = runner.run(["/usr/bin/touch", "made-here"], timeout_s=10, workdir=workdir)
    assert inside.returncode == 0 and (workdir / "made-here").exists()
    target = Path.home() / f".sensai-sandbox-probe-{os.getpid()}"
    outside = runner.run(["/usr/bin/touch", str(target)], timeout_s=10, workdir=workdir)
    assert outside.returncode != 0 and not target.exists()
    slow = runner.run(["/bin/sleep", "5"], timeout_s=0.5, workdir=workdir)
    assert slow.timed_out
    with pytest.raises(ValueError):
        runner.run(["bin/sh", "-c", "echo"], timeout_s=1, workdir=workdir)
