"""Deterministic checks over a session's shape-only events (S5).

Each check counts one failure pattern. A check that reaches its threshold "fires": it becomes independent
evidence (`deterministic_check`) and the basis of a Finding. The model never decides what fired.
"""

from __future__ import annotations

import hashlib
from collections.abc import Callable, Sequence
from dataclasses import dataclass
from typing import Any

from butler_supervisor.application.evidence import EventView
from butler_supervisor.domain.primitives import EvidenceRef, sha256_hex

Predicate = Callable[[dict[str, Any]], bool]


def _returned(payload: dict[str, Any], key: str) -> dict[str, Any]:
    return payload.get(key) or {}


def _any_returned(payload: dict[str, Any], key: str = "memory_tiers_returned") -> bool:
    return any((v or 0) > 0 for v in _returned(payload, key).values())


@dataclass(frozen=True)
class Detector:
    name: str
    event_type: str
    category: str
    component: str
    threshold: int
    description: str
    matches: Predicate


DETECTORS: tuple[Detector, ...] = (
    Detector("sources_not_cited", "turn.reflection", "retrieval", "retrieval_plan", 2,
             "Memory was retrieved for an answer but the answer cited none of it.",
             lambda p: _any_returned(p) and p.get("citation_coverage") == "none"),
    Detector("procedural_unused", "turn.reflection", "memory", "memory.procedural", 2,
             "Procedural memory was returned but not cited.",
             lambda p: (_returned(p, "memory_tiers_returned").get("procedural") or 0) > 0
             and "procedural" not in (p.get("memory_tiers_cited") or ())),
    Detector("answers_retried", "user.correction", "routing", "model_router", 2,
             "The person asked again or for the larger model.",
             lambda p: p.get("kind") in {"retry", "larger_model"}),
    Detector("answers_stopped", "user.correction", "workflow", "conversation", 2,
             "The person stopped an answer while it was being written.",
             lambda p: p.get("kind") == "stop"),
    Detector("card_failures", "turn.reflection", "prompt", "reflect.card", 2,
             "The reasoning card could not be produced.",
             lambda p: p.get("card_status") in {"invalid", "timeout", "error"}),
    Detector("call_failures", "model.call", "routing", "runtime", 2,
             "A model call ended in an error or a timeout.",
             lambda p: p.get("outcome") in {"error", "timeout"}),
    Detector("empty_memory", "memory.search", "retrieval", "memory_index", 3,
             "A memory search returned nothing.",
             lambda p: not _any_returned(p, "returned")),
    Detector("tools_refused", "tool.proposal", "skill", "tool_registry", 2,
             "A tool the model proposed was refused.",
             lambda p: p.get("status") in {"denied", "not_allowed", "invalid_arguments"}),
)


@dataclass(frozen=True)
class CheckResult:
    detector: Detector
    session_id: str
    count: int
    total: int
    event_ids: tuple[str, ...]
    evidence: EvidenceRef

    @property
    def fired(self) -> bool:
        return self.count >= self.detector.threshold

    @property
    def signature(self) -> str:
        """Deduplication key for the Finding: the same pattern in the same component, across sessions."""
        d = self.detector
        return sha256_hex({"category": d.category, "component": d.component, "pattern": d.name})

    def for_model(self) -> dict[str, Any]:
        return {"evidence_id": self.evidence.evidence_id, "check": self.detector.name, "fired": self.fired,
                "count": self.count, "out_of": self.total, "meaning": self.detector.description}


def run_checks(session_id: str, events: Sequence[EventView]) -> tuple[CheckResult, ...]:
    """Every check with at least one relevant event; fired ones first."""
    results = []
    for detector in DETECTORS:
        relevant = [e for e in events if e.event_type == detector.event_type]
        if not relevant:
            continue
        hits = tuple(e.event_id for e in relevant if detector.matches(e.payload))
        body = {"check": detector.name, "session": session_id, "events": sorted(hits), "total": len(relevant)}
        digest = sha256_hex(body)
        evidence = EvidenceRef(
            evidence_id="ck-" + hashlib.sha256(f"{session_id}|{detector.name}|{digest}".encode()).hexdigest()[:20],
            source_type="deterministic_check", source_id=f"check.{detector.name}", source_version="detectors-v1",
            content_hash=digest, observed_at=max(e.occurred_at for e in relevant))
        results.append(CheckResult(detector, session_id, len(hits), len(relevant), hits, evidence))
    return tuple(sorted(results, key=lambda r: (not r.fired, r.detector.name)))
