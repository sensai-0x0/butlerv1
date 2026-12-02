"""JSON (de)serialization for tuple-valued domain fields."""

from __future__ import annotations

import json

from ...domain.evidence import Evidence, EvidenceKind


def dump_strings(values: tuple[str, ...]) -> str:
    return json.dumps(list(values))


def load_strings(raw: str) -> tuple[str, ...]:
    data = json.loads(raw or "[]")
    if not isinstance(data, list):
        raise ValueError("expected a JSON list")
    return tuple(str(v) for v in data)


def dump_evidence(evidence: tuple[Evidence, ...]) -> str:
    return json.dumps([{"kind": e.kind.value, "ref": e.ref, "note": e.note} for e in evidence])


def load_evidence(raw: str) -> tuple[Evidence, ...]:
    data = json.loads(raw or "[]")
    return tuple(Evidence(kind=EvidenceKind(d["kind"]), ref=d["ref"], note=d.get("note", "")) for d in data)


def dump_pairs(pairs: tuple[tuple[str, str], ...]) -> str:
    return json.dumps(dict(pairs), sort_keys=True)


def load_pairs(raw: str) -> tuple[tuple[str, str], ...]:
    data = json.loads(raw or "{}")
    return tuple(sorted((str(k), str(v)) for k, v in data.items()))
