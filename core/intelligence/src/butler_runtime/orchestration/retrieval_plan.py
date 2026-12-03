"""Retrieval plan (ADR-0021): which product memory tiers to search, in which order, without a model call.

Same style as complexity.py: a fixed table by task family, adjusted by plain wording cues. Butler's behaviour
bundle may override the table (S6); until then these defaults apply.
"""

from __future__ import annotations

import re
from dataclasses import dataclass

from butler_runtime.api.messages import ModelRequest, TextPart
from butler_runtime.api.supervision import SearchableMemoryTier

DEFAULT_FAMILY_TIERS: dict[str, tuple[SearchableMemoryTier, ...]] = {
    "chat": ("semantic", "episodic"),
    "reason": ("semantic", "episodic"),
    "plan": ("procedural", "semantic", "episodic"),
}
FALLBACK_TIERS: tuple[SearchableMemoryTier, ...] = ("semantic",)
DEFAULT_PER_TIER = 3

_PROCEDURAL = re.compile(r"\b(how (do|should|can) (i|we)|steps?|routine|usually|workflow|process|checklist)\b", re.I)
_EPISODIC = re.compile(r"\b(last (time|week|month)|when did|we decided|earlier|yesterday|previous(ly)?|ago|"
                       r"what did (i|we))\b", re.I)


@dataclass(frozen=True)
class RetrievalPlan:
    tiers: tuple[SearchableMemoryTier, ...]
    per_tier: int
    reasons: tuple[str, ...]


def _question(request: ModelRequest) -> str:
    for message in reversed(request.messages):
        if message.role == "user":
            return " ".join(p.text for p in message.content if isinstance(p, TextPart))
    return ""


def _first(tiers: tuple[SearchableMemoryTier, ...], tier: SearchableMemoryTier) -> tuple[SearchableMemoryTier, ...]:
    return (tier, *[t for t in tiers if t != tier])


def plan(request: ModelRequest, family_tiers: dict[str, tuple[SearchableMemoryTier, ...]] | None = None,
         per_tier: int = DEFAULT_PER_TIER, *, procedural_cues: bool = True,
         episodic_cues: bool = True) -> RetrievalPlan:
    table = family_tiers or DEFAULT_FAMILY_TIERS
    family = request.model_profile.split(".", 1)[0]
    tiers = table.get(family, FALLBACK_TIERS)
    reasons = [f"family:{family}" if family in table else "family:fallback"]
    question = _question(request)
    if episodic_cues and _EPISODIC.search(question):
        tiers = _first(tiers, "episodic")
        reasons.append("cue:episodic")
    if procedural_cues and _PROCEDURAL.search(question):  # applied last, so "how did we usually…" puts procedures first
        tiers = _first(tiers, "procedural")
        reasons.append("cue:procedural")
    return RetrievalPlan(tiers=tiers[:3], per_tier=per_tier, reasons=tuple(reasons))
