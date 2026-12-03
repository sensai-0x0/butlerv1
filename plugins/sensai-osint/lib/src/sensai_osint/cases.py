"""Cases and scope. No tool runs outside an open case; active probing needs an explicit, authorised scope."""

from __future__ import annotations

import ipaddress
import tomllib
from datetime import datetime
from enum import StrEnum
from pathlib import Path
from typing import Self

from pydantic import Field, model_validator

from sensai_osint.models import (
    PERSON_SUBJECTS,
    EntityRef,
    EntityType,
    LawfulBasis,
    Strict,
    SubjectKind,
    normalise,
)

# Which lawful bases fit which subjects. A person case without one of these is refused at open.
ALLOWED_BASES: dict[SubjectKind, frozenset[LawfulBasis]] = {
    SubjectKind.INFRASTRUCTURE: frozenset(LawfulBasis) - {LawfulBasis.SELF},
    SubjectKind.ORGANISATION: frozenset(LawfulBasis) - {LawfulBasis.SELF},
    SubjectKind.PUBLIC_FIGURE: frozenset({LawfulBasis.DUE_DILIGENCE, LawfulBasis.PUBLIC_INTEREST_RESEARCH,
                                          LawfulBasis.LEGAL_CLAIM, LawfulBasis.CONSENT}),
    SubjectKind.PRIVATE_PERSON: frozenset({LawfulBasis.CONSENT, LawfulBasis.DUE_DILIGENCE, LawfulBasis.LEGAL_CLAIM,
                                           LawfulBasis.SAFETY}),
    SubjectKind.SELF: frozenset({LawfulBasis.SELF}),
}


class CaseStatus(StrEnum):
    OPEN = "open"
    CLOSED = "closed"


class Scope(Strict):
    """Targets authorised for ACTIVE probing (passive lookups don't need scope). Loaded from a signed scope file."""

    domains: tuple[str, ...] = ()  # a domain authorises itself and its subdomains
    netblocks: tuple[str, ...] = ()
    authorisation: str = Field(default="", max_length=500)  # who authorised testing, reference to the agreement

    @model_validator(mode="after")
    def _normalise(self) -> Self:
        for domain in self.domains:
            normalise(EntityType.DOMAIN, domain)
        for block in self.netblocks:
            ipaddress.ip_network(block, strict=False)
        if (self.domains or self.netblocks) and not self.authorisation:
            raise ValueError("a scope with targets must name its authorisation")
        return self

    @classmethod
    def from_file(cls, path: Path) -> Scope:
        data = tomllib.loads(path.read_text(encoding="utf-8"))
        return cls.model_validate(data.get("scope", data))

    def covers(self, entity: EntityRef) -> bool:
        match entity.type:
            case EntityType.DOMAIN:
                return any(entity.value == d or entity.value.endswith("." + d) for d in self.domains)
            case EntityType.IP:
                address = ipaddress.ip_address(entity.value)
                return any(address in ipaddress.ip_network(b, strict=False) for b in self.netblocks)
            case EntityType.SERVICE:
                host = entity.value.rsplit(":", 1)[0]
                return self.covers(EntityRef(type=EntityType.IP, value=host)) if _is_ip(host) else False
            case _:
                return False


def _is_ip(text: str) -> bool:
    try:
        ipaddress.ip_address(text)
    except ValueError:
        return False
    return True


class CaseSpec(Strict):
    """What a person supplies to open a case."""

    title: str = Field(min_length=1, max_length=200)
    subject_kind: SubjectKind
    subjects: tuple[EntityRef, ...] = Field(min_length=1, max_length=20)
    purpose: str = Field(min_length=10, max_length=2000)
    basis: LawfulBasis
    evidence: str = Field(default="", max_length=1000)  # consent record, engagement letter, matter number…
    scope: Scope = Scope()
    max_depth: int = Field(default=3, ge=1, le=6)
    step_budget: int = Field(default=60, ge=1, le=500)

    @model_validator(mode="after")
    def _basis_fits(self) -> Self:
        if self.basis not in ALLOWED_BASES[self.subject_kind]:
            raise ValueError(f"{self.basis.value} is not a lawful basis for a {self.subject_kind.value} case")
        if self.subject_kind in PERSON_SUBJECTS - {SubjectKind.SELF} and not self.evidence:
            raise ValueError("a person case needs evidence of its basis (consent record, matter number, mandate)")
        return self

    @property
    def is_person_case(self) -> bool:
        return self.subject_kind in PERSON_SUBJECTS


class Case(Strict):
    case_id: str
    spec: CaseSpec
    status: CaseStatus = CaseStatus.OPEN
    opened_at: datetime
    authentication: str  # how the person confirmed opening ("local_authentication:biometry", "none:org-case", …)
