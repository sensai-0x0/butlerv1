"""Domain <-> JSON-compatible values. Stdlib-only; shared by Postgres, the journal and the snapshot.

Decoders validate as they go: anything read from disk or a database is untrusted until it
round-trips through a domain constructor (which enforces its own invariants).
"""

from __future__ import annotations

from collections.abc import Mapping
from typing import Any

from ..domain._common import iso, parse_iso
from ..domain.evidence import Evidence, EvidenceKind
from ..domain.experience import Experience, ExperienceKind
from ..domain.knowledge import KnowledgeItem, KnowledgeKind, KnowledgeStatus, Provenance
from ..domain.phase_review import Insight, InsightKind

PROVENANCE_FIELDS = ("proposed_by", "approved_by", "source_session", "candidate_id", "content_hash")


class CodecError(ValueError):
    """Stored data did not match the expected shape."""


def _require(data: Mapping[str, Any], key: str, kind: type) -> Any:
    value = data.get(key)
    if not isinstance(value, kind):
        raise CodecError(f"field {key!r} must be {kind.__name__}")
    return value


def evidence_to_json(evidence: tuple[Evidence, ...]) -> list[dict[str, str]]:
    return [{"kind": e.kind.value, "ref": e.ref, "note": e.note} for e in evidence]


def evidence_from_json(raw: Any) -> tuple[Evidence, ...]:
    if not isinstance(raw, list):
        raise CodecError("evidence must be a list")
    try:
        return tuple(Evidence(EvidenceKind(d["kind"]), str(d["ref"]), str(d.get("note", ""))) for d in raw)
    except (KeyError, TypeError, ValueError) as exc:
        raise CodecError(f"invalid evidence: {exc}") from exc


def attributes_to_json(pairs: tuple[tuple[str, str], ...]) -> dict[str, str]:
    return dict(pairs)


def attributes_from_json(raw: Any) -> tuple[tuple[str, str], ...]:
    if not isinstance(raw, Mapping):
        raise CodecError("attributes must be an object")
    return tuple(sorted((str(k), str(v)) for k, v in raw.items()))


def provenance_to_json(p: Provenance) -> dict[str, str]:
    return {name: getattr(p, name) for name in PROVENANCE_FIELDS}


def provenance_from_json(raw: Any) -> Provenance:
    if not isinstance(raw, Mapping):
        raise CodecError("provenance must be an object")
    return Provenance(**{name: str(_require(raw, name, str)) for name in PROVENANCE_FIELDS})


def experience_to_json(e: Experience) -> dict[str, Any]:
    return {
        "id": e.id,
        "session_id": e.session_id,
        "kind": e.kind.value,
        "summary": e.summary,
        "source": e.source,
        "attributes": attributes_to_json(e.attributes),
        "occurred_at": iso(e.occurred_at),
    }


def experience_from_json(data: Any) -> Experience:
    if not isinstance(data, Mapping):
        raise CodecError("experience must be an object")
    try:
        return Experience(
            id=_require(data, "id", str),
            session_id=_require(data, "session_id", str),
            kind=ExperienceKind(_require(data, "kind", str)),
            summary=_require(data, "summary", str),
            source=_require(data, "source", str),
            attributes=attributes_from_json(data.get("attributes", {})),
            occurred_at=parse_iso(_require(data, "occurred_at", str)),
        )
    except ValueError as exc:
        raise CodecError(f"invalid experience: {exc}") from exc


def knowledge_to_json(k: KnowledgeItem) -> dict[str, Any]:
    return {
        "id": k.id,
        "key": k.key,
        "version": k.version,
        "kind": k.kind.value,
        "title": k.title,
        "body": k.body,
        "scope": list(k.scope),
        "confidence": k.confidence,
        "evidence": evidence_to_json(k.evidence),
        "provenance": provenance_to_json(k.provenance),
        "status": k.status.value,
        "supersedes": k.supersedes,
        "superseded_by": k.superseded_by,
        "created_at": iso(k.created_at),
        "agent": k.agent,
    }


def knowledge_from_json(data: Any) -> KnowledgeItem:
    if not isinstance(data, Mapping):
        raise CodecError("knowledge item must be an object")
    scope = _require(data, "scope", list)
    confidence = data.get("confidence")
    if not isinstance(confidence, int | float) or isinstance(confidence, bool):
        raise CodecError("field 'confidence' must be a number")
    try:
        return KnowledgeItem(
            id=_require(data, "id", str),
            key=_require(data, "key", str),
            version=_require(data, "version", int),
            kind=KnowledgeKind(_require(data, "kind", str)),
            title=_require(data, "title", str),
            body=_require(data, "body", str),
            scope=tuple(str(s) for s in scope),
            confidence=float(confidence),
            evidence=evidence_from_json(data.get("evidence")),
            provenance=provenance_from_json(data.get("provenance")),
            status=KnowledgeStatus(_require(data, "status", str)),
            supersedes=data.get("supersedes"),
            superseded_by=data.get("superseded_by"),
            created_at=parse_iso(_require(data, "created_at", str)),
            agent=data.get("agent") if isinstance(data.get("agent"), str) else None,
        )
    except ValueError as exc:
        raise CodecError(f"invalid knowledge item: {exc}") from exc


def insight_to_json(i: Insight) -> dict[str, Any]:
    return {
        "kind": i.kind.value,
        "title": i.title,
        "detail": i.detail,
        "sessions": i.sessions,
        "evidence": evidence_to_json(i.evidence),
        "proposes": i.proposes.value if i.proposes else None,
        "key": i.key,
    }


def insight_from_json(data: Any) -> Insight:
    if not isinstance(data, Mapping):
        raise CodecError("insight must be an object")
    try:
        proposes = data.get("proposes")
        return Insight(
            kind=InsightKind(_require(data, "kind", str)),
            title=_require(data, "title", str),
            detail=_require(data, "detail", str),
            sessions=int(data.get("sessions") or 0),
            evidence=evidence_from_json(data.get("evidence", [])),
            proposes=KnowledgeKind(proposes) if proposes else None,
            key=data.get("key"),
        )
    except (TypeError, ValueError) as exc:
        raise CodecError(f"invalid insight: {exc}") from exc
