"""Cases, scope and the ethics policy: hard limits deny, grey areas pause, output screening drops or holds."""

from __future__ import annotations

import pytest
from pydantic import ValidationError

from sensai_osint.cases import CaseSpec, Scope
from sensai_osint.models import Activity, DataCategory, EntityRef, EntityType, Finding, SubjectKind, normalise
from sensai_osint.policy import ToolProfile, Verdict, classify_text, evaluate, screen

D, E = EntityType.DOMAIN, EntityType.EMAIL


def spec(kind: SubjectKind = SubjectKind.ORGANISATION, **changes: object) -> CaseSpec:
    base = {"title": "Acme review", "subject_kind": kind, "subjects": [{"type": "domain", "value": "acme.example"}],
            "purpose": "Map Acme's external footprint for a vendor review", "basis": "due_diligence",
            "evidence": "Vendor review VR-12"}
    return CaseSpec.model_validate(base | changes)


PASSIVE = ToolProfile("crtsh", Activity.PASSIVE, frozenset({DataCategory.INFRASTRUCTURE}))
ACTIVE = ToolProfile("nmap", Activity.ACTIVE, frozenset({DataCategory.INFRASTRUCTURE}))


def test_normalisation() -> None:
    assert normalise(D, "WWW.Acme.Example.") == "www.acme.example"
    assert normalise(EntityType.ASN, "as13335") == "AS13335"
    assert normalise(EntityType.NETBLOCK, "10.0.0.7/24") == "10.0.0.0/24"
    for kind, bad in [(D, "not a domain"), (E, "nobody"), (EntityType.IP, "999.1.1.1"), (EntityType.ASN, "ASX")]:
        with pytest.raises(ValueError):
            normalise(kind, bad)


def test_case_bases_and_evidence() -> None:
    with pytest.raises(ValidationError, match="lawful basis"):
        spec(SubjectKind.PRIVATE_PERSON, basis="authorised_security_test")
    with pytest.raises(ValidationError, match="evidence"):
        spec(SubjectKind.PRIVATE_PERSON, basis="consent", evidence="")
    assert spec(SubjectKind.SELF, basis="self", evidence="").is_person_case
    with pytest.raises(ValidationError, match="authorisation"):
        Scope(domains=("acme.example",))


def test_scope_coverage() -> None:
    scope = Scope(domains=("acme.example",), netblocks=("203.0.113.0/24",), authorisation="SOW-7 signed 2026-11-30")
    assert scope.covers(EntityRef(type=D, value="mail.acme.example"))
    assert not scope.covers(EntityRef(type=D, value="acme.example.evil.test"))
    assert scope.covers(EntityRef(type=EntityType.IP, value="203.0.113.9"))
    assert scope.covers(EntityRef(type=EntityType.SERVICE, value="203.0.113.9:443/tcp"))
    assert not scope.covers(EntityRef(type=E, value="a@acme.example"))


def test_passive_infrastructure_runs() -> None:
    assert evaluate(spec(), PASSIVE, EntityRef(type=D, value="acme.example")).verdict is Verdict.ALLOW


def test_active_probes_need_scope_and_approval() -> None:
    target = EntityRef(type=D, value="acme.example")
    denied = evaluate(spec(), ACTIVE, target)
    assert denied.verdict is Verdict.DENY and "active_out_of_scope" in denied.triggers
    scoped = spec(scope={"domains": ["acme.example"], "authorisation": "SOW-7"})
    paused = evaluate(scoped, ACTIVE, target)
    assert paused.verdict is Verdict.PAUSE and paused.triggers == ("active_probe:acme.example",)
    assert evaluate(scoped, ACTIVE, target, frozenset(paused.triggers)).verdict is Verdict.ALLOW
    person = spec(SubjectKind.SELF, basis="self", subjects=[{"type": "domain", "value": "me.example"}],
                  scope={"domains": ["me.example"], "authorisation": "my own domain"})
    assert evaluate(person, ACTIVE, EntityRef(type=D, value="me.example")).verdict is Verdict.DENY


def test_pivot_onto_a_person_pauses() -> None:
    email = EntityRef(type=E, value="jane@acme.example")
    profile = ToolProfile("holehe", Activity.PASSIVE, frozenset({DataCategory.ONLINE_PRESENCE}))
    decision = evaluate(spec(), profile, email)
    assert decision.verdict is Verdict.PAUSE and decision.triggers == ("pivot_to_person:jane@acme.example",)
    private = spec(SubjectKind.PRIVATE_PERSON, basis="consent", subjects=[{"type": "email", "value": "jane@x.test"}])
    assert evaluate(private, profile, EntityRef(type=E, value="jane@x.test")).verdict is Verdict.ALLOW
    other = evaluate(private, profile, EntityRef(type=E, value="john@x.test"))
    assert other.verdict is Verdict.PAUSE and other.triggers[0].startswith("other_person:")


@pytest.mark.parametrize("profile", [
    ToolProfile("x", Activity.PASSIVE, frozenset({DataCategory.SPECIAL_CATEGORY})),
    ToolProfile("x", Activity.PASSIVE, frozenset({DataCategory.PRECISE_LOCATION})),
    ToolProfile("x", Activity.PASSIVE, frozenset(), contacts_subject=True),
])
def test_hard_limits_are_never_overridable(profile: ToolProfile) -> None:
    decision = evaluate(spec(), profile, EntityRef(type=D, value="acme.example"), frozenset({"anything"}))
    assert decision.verdict is Verdict.DENY


def test_classifier() -> None:
    assert DataCategory.SPECIAL_CATEGORY in classify_text("was diagnosed with cancer")
    assert DataCategory.MINOR in classify_text("their son, aged 12")
    assert DataCategory.PRECISE_LOCATION in classify_text("seen at -34.92849, 138.60074")
    assert DataCategory.HOME_ADDRESS in classify_text("lives at 12 Smith Street")
    assert classify_text("Registrar: Example Registrar Ltd") == frozenset()


def test_screen_drops_and_holds() -> None:
    found = (
        Finding(entity=EntityRef(type=D, value="acme.example"), attributes={"registrar": "R Ltd"}),
        Finding(entity=EntityRef(type=EntityType.PERSON, value="Jane Doe"), attributes={"note": "diagnosed with HIV"}),
        Finding(entity=EntityRef(type=E, value="jane@acme.example"), attributes={"addr": "4 Long Road"}),
    )
    org = screen(spec(), found)
    assert len(org.kept) == 1 and org.dropped == 1 and len(org.quarantined) == 1
    assert org.drop_reasons == ("special_category",)
    contact = Finding(entity=EntityRef(type=E, value="jane@x.test"),
                      categories=frozenset({DataCategory.PERSONAL_CONTACT}))
    person = spec(SubjectKind.PRIVATE_PERSON, basis="consent", subjects=[{"type": "email", "value": "jane@x.test"}])
    assert len(screen(person, (contact,)).kept) == 1  # personal contact is expected in a person case
    assert len(screen(spec(), (contact,)).quarantined) == 1  # …but held in an organisation case
