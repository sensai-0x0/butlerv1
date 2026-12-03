"""Epistemic discipline for model-written reflection claims (S5, dossier §5).

The model's output is untrusted. Every claim is re-labelled here, never trusted as given:
- a citation the bundle did not contain is dropped;
- a factual claim (observed or inferred) left without evidence becomes a hypothesis;
- the model can never verify: "verified" becomes "observed" (or a hypothesis without evidence);
- decisions belong to governance, so a "decision" becomes a hypothesis;
- candidate lessons about Butler are always hypotheses until something independent supports them.
"""

from __future__ import annotations

from collections.abc import Iterable
from dataclasses import dataclass
from typing import Any

from butler_supervisor.domain.primitives import Claim, EpistemicStatus

CLAIM_LISTS = ("observations", "outcomes", "failures", "corrections", "uncertainties", "candidate_lessons")
MAX_CLAIMS_PER_LIST = 8

_CLAIM_SCHEMA = {
    "type": "object", "additionalProperties": False, "required": ["text", "epistemic_status", "evidence_ids"],
    "properties": {
        "text": {"type": "string", "minLength": 1, "maxLength": 500},
        "epistemic_status": {"enum": ["observed", "inferred", "hypothesis"]},
        "evidence_ids": {"type": "array", "maxItems": 10, "items": {"type": "string", "maxLength": 128}},
    },
}
OUTPUT_SCHEMA: dict[str, Any] = {
    "type": "object", "additionalProperties": False, "required": list(CLAIM_LISTS),
    "properties": {name: {"type": "array", "maxItems": MAX_CLAIMS_PER_LIST, "items": _CLAIM_SCHEMA}
                   for name in CLAIM_LISTS},
}


@dataclass(frozen=True)
class Grounded:
    claims: dict[str, tuple[Claim, ...]]
    downgraded: int
    dropped_citations: int


def _status(raw: Any) -> EpistemicStatus:
    try:
        return EpistemicStatus(raw)
    except ValueError:
        return EpistemicStatus.HYPOTHESIS


def ground_claim(raw: Any, known: frozenset[str], *, lesson: bool = False) -> tuple[Claim | None, int, int]:
    """One claim → (claim or None, downgraded 0/1, citations dropped)."""
    if not isinstance(raw, dict) or not isinstance(raw.get("text"), str) or not raw["text"].strip():
        return None, 0, 0
    cited = [c for c in raw.get("evidence_ids") or () if isinstance(c, str)]
    kept = tuple(dict.fromkeys(c for c in cited if c in known))[:10]
    asked = _status(raw.get("epistemic_status"))
    status = asked
    if status is EpistemicStatus.VERIFIED:
        status = EpistemicStatus.OBSERVED
    if status is EpistemicStatus.DECISION or lesson:
        status = EpistemicStatus.HYPOTHESIS
    if status in {EpistemicStatus.OBSERVED, EpistemicStatus.INFERRED} and not kept:
        status = EpistemicStatus.HYPOTHESIS
    claim = Claim(text=raw["text"].strip()[:500], epistemic_status=status, evidence_ids=kept)
    return claim, int(status is not asked), len(cited) - len(kept)


def ground(output: Any, known: Iterable[str]) -> Grounded:
    known_ids = frozenset(known)
    claims: dict[str, tuple[Claim, ...]] = {}
    downgraded = dropped = 0
    data = output if isinstance(output, dict) else {}
    for name in CLAIM_LISTS:
        kept = []
        raw_list = data.get(name)
        for raw in (raw_list if isinstance(raw_list, list) else [])[:MAX_CLAIMS_PER_LIST]:
            claim, down, lost = ground_claim(raw, known_ids, lesson=name == "candidate_lessons")
            downgraded, dropped = downgraded + down, dropped + lost
            if claim is not None:
                kept.append(claim)
        claims[name] = tuple(kept)
    return Grounded(claims, downgraded, dropped)
