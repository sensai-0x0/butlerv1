"""Workflow suggestions from the collected graph (organisation and infrastructure facts only).

Each suggestion names a workflow Butler could offer, the evidence (entity keys, never person values) and a
confidence. They are inputs for Butler's workflow suggestions; nothing runs from here.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass
from datetime import UTC, datetime, timedelta

from sensai_osint.models import PERSON_TYPES, EntityType
from sensai_osint.store.repo import Store

EXPIRY_WINDOW = timedelta(days=60)


@dataclass(frozen=True)
class Suggestion:
    workflow: str
    title: str
    evidence: tuple[str, ...]
    confidence: float

    def as_dict(self) -> dict[str, object]:
        return asdict(self)


def _parse_date(text: str) -> datetime | None:
    for fmt in ("%Y-%m-%dT%H:%M:%SZ", "%Y-%m-%dT%H:%M:%S%z", "%Y-%m-%d", "%d-%b-%Y"):
        try:
            parsed = datetime.strptime(text.strip()[:25], fmt)
        except ValueError:
            continue
        return parsed if parsed.tzinfo else parsed.replace(tzinfo=UTC)
    return None


def suggestions(store: Store, case_id: str) -> list[Suggestion]:
    entities = [e for e in store.entities(case_id) if e.ref.type not in PERSON_TYPES]
    edges = store.edges(case_id)
    found: list[Suggestion] = []
    lookalikes = [s for s, _, relation, _ in edges if relation == "lookalike_of"]
    for key in lookalikes:
        mail = any(o["attributes"].get("mx") for o in store.observations(key))
        found.append(Suggestion("brand-protection-review", "Review a registered lookalike domain"
                                + (" that can receive email" if mail else ""), (key,), 0.8 if mail else 0.6))
    for entity in entities:
        for observation in store.observations(entity.key):
            attributes = observation["attributes"]
            if entity.ref.type is EntityType.IP and attributes.get("vulns"):
                found.append(Suggestion("exposed-service-remediation",
                                        f"Verify and patch {len(attributes['vulns'])} known vulnerabilities on a host",
                                        (entity.key,), 0.75))
            expires = _parse_date(str(attributes.get("expires", ""))) if attributes.get("expires") else None
            if expires and expires - store.clock() <= EXPIRY_WINDOW:
                found.append(Suggestion("domain-renewal", "Renew a domain that expires within 60 days",
                                        (entity.key,), 0.9))
    subdomains = [s for s, _, relation, _ in edges if relation == "subdomain_of"]
    if len(subdomains) >= 10:
        found.append(Suggestion("attack-surface-review", f"Review {len(subdomains)} discovered subdomains",
                                tuple(subdomains[:20]), 0.6))
    return sorted(found, key=lambda s: -s.confidence)
