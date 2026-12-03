"""Domain model: cases, subjects, entities, observations and edges, with provenance on everything."""

from __future__ import annotations

import hashlib
import ipaddress
import re
from datetime import UTC, datetime
from enum import StrEnum
from typing import Any

from pydantic import BaseModel, ConfigDict, Field, field_validator


class Strict(BaseModel):
    model_config = ConfigDict(frozen=True, extra="forbid", str_strip_whitespace=True)


class EntityType(StrEnum):
    DOMAIN = "domain"
    IP = "ip"
    ASN = "asn"
    NETBLOCK = "netblock"
    CERTIFICATE = "certificate"
    URL = "url"
    SERVICE = "service"  # ip:port/protocol
    EMAIL = "email"
    USERNAME = "username"
    ACCOUNT = "account"  # a profile on a named platform
    PERSON = "person"
    ORGANISATION = "organisation"
    DOCUMENT = "document"
    PHONE = "phone"


# Entities that describe people; anything of these types is person data (sealed at rest, never sent to a cloud
# model, subject to the strictest ethics rules).
PERSON_TYPES: frozenset[EntityType] = frozenset(
    {EntityType.PERSON, EntityType.EMAIL, EntityType.USERNAME, EntityType.ACCOUNT, EntityType.PHONE})


class SubjectKind(StrEnum):
    INFRASTRUCTURE = "infrastructure"
    ORGANISATION = "organisation"
    PUBLIC_FIGURE = "public_figure"  # in their public role only
    PRIVATE_PERSON = "private_person"
    SELF = "self"


PERSON_SUBJECTS: frozenset[SubjectKind] = frozenset(
    {SubjectKind.PUBLIC_FIGURE, SubjectKind.PRIVATE_PERSON, SubjectKind.SELF})


class LawfulBasis(StrEnum):
    CONSENT = "consent"
    DUE_DILIGENCE = "due_diligence"
    LEGAL_CLAIM = "legal_claim"
    SAFETY = "safety"
    SELF = "self"
    AUTHORISED_SECURITY_TEST = "authorised_security_test"
    PUBLIC_INTEREST_RESEARCH = "public_interest_research"


class Activity(StrEnum):
    PASSIVE = "passive"  # reads existing data about the target
    ACTIVE = "active"  # sends traffic to the target's systems


class DataCategory(StrEnum):
    INFRASTRUCTURE = "infrastructure"
    ORGANISATION = "organisation"
    PROFESSIONAL_CONTACT = "professional_contact"
    PERSONAL_CONTACT = "personal_contact"
    ONLINE_PRESENCE = "online_presence"
    HOME_ADDRESS = "home_address"
    PRECISE_LOCATION = "precise_location"
    SPECIAL_CATEGORY = "special_category"  # health, sexuality, religion, politics, biometrics, ethnicity, unions
    MINOR = "minor"
    CREDENTIAL_EXPOSURE = "credential_exposure"
    DOCUMENT_METADATA = "document_metadata"


def now() -> datetime:
    return datetime.now(UTC)


_DOMAIN = re.compile(r"^(?=.{1,253}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$")
_EMAIL = re.compile(r"^[^@\s]{1,64}@([a-z0-9-]+\.)+[a-z]{2,63}$")
_USERNAME = re.compile(r"^[A-Za-z0-9._-]{2,64}$")


def normalise(kind: EntityType, value: str) -> str:
    """Canonical form used for identity; raises ValueError for values that are not of the type."""
    text = value.strip()
    match kind:
        case EntityType.DOMAIN:
            text = text.lower().rstrip(".")
            if not _DOMAIN.match(text):
                raise ValueError(f"not a domain: {value!r}")
        case EntityType.IP:
            text = str(ipaddress.ip_address(text))
        case EntityType.NETBLOCK:
            text = str(ipaddress.ip_network(text, strict=False))
        case EntityType.ASN:
            text = "AS" + text.upper().removeprefix("AS")
            if not text[2:].isdigit():
                raise ValueError(f"not an ASN: {value!r}")
        case EntityType.EMAIL:
            text = text.lower()
            if not _EMAIL.match(text):
                raise ValueError(f"not an email address: {value!r}")
        case EntityType.USERNAME:
            if not _USERNAME.match(text):
                raise ValueError(f"not a username: {value!r}")
        case _:
            if not text or len(text) > 512:
                raise ValueError(f"empty or oversized {kind.value}")
    return text


def entity_key(case_id: str, kind: EntityType, normalised: str) -> str:
    return hashlib.sha256(f"{case_id}|{kind.value}|{normalised}".encode()).hexdigest()[:32]


class EntityRef(Strict):
    """An entity as a tool or a person names it, before it is stored."""

    type: EntityType
    value: str = Field(min_length=1, max_length=512)

    @field_validator("value")
    @classmethod
    def _check(cls, value: str, info: Any) -> str:
        return normalise(info.data["type"], value) if "type" in info.data else value

    def key(self, case_id: str) -> str:
        return entity_key(case_id, self.type, self.value)


class Finding(Strict):
    """What one tool run says about one entity: attributes, data categories, confidence."""

    entity: EntityRef
    attributes: dict[str, Any] = Field(default_factory=dict)
    categories: frozenset[DataCategory] = frozenset()
    confidence: float = Field(default=0.8, ge=0.0, le=1.0)


class Link(Strict):
    source: EntityRef
    target: EntityRef
    relation: str = Field(pattern=r"^[a-z][a-z_]{1,40}$")
    confidence: float = Field(default=0.8, ge=0.0, le=1.0)


class ParseResult(Strict):
    findings: tuple[Finding, ...] = ()
    links: tuple[Link, ...] = ()

    @property
    def entities(self) -> tuple[EntityRef, ...]:
        seen: dict[tuple[str, str], EntityRef] = {}
        for ref in [f.entity for f in self.findings] + [r for link in self.links for r in (link.source, link.target)]:
            seen.setdefault((ref.type.value, ref.value), ref)
        return tuple(seen.values())
