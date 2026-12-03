"""Session reflection (S5): deterministic checks, then one grounded model reflection, then findings and memory.

The model is reached only through `host.model.generate` (Butler.app runs it under its consent, routing and
validation); the Supervisor never holds provider keys. If the model is unavailable the reflection is written from
the deterministic checks alone. Nothing here can approve, promote or change Butler.
"""

from __future__ import annotations

import hashlib
from collections.abc import Callable
from dataclasses import dataclass
from typing import Any

from sqlalchemy import func, select

from butler_supervisor.api.protocol import ReflectResult
from butler_supervisor.application.detectors import CheckResult, run_checks
from butler_supervisor.application.evidence import EventView, EvidenceBundle, session_events
from butler_supervisor.application.findings import FindingBook
from butler_supervisor.application.grounding import OUTPUT_SCHEMA, Grounded, ground
from butler_supervisor.application.improve import Improver
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.domain.memory import MemoryType, SourceRecord, SupervisorMemoryRecord
from butler_supervisor.domain.primitives import ActorType, Claim, EpistemicStatus
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.domain.reflections import Finding, Reflection
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.clock import Clock, from_us, system_clock, to_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.memory_search import search
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES

PROFILE = "supervise.reflect"
PROMPT_VERSION = "supervise-v1"  # the runtime prompt family `supervise`, version 1
DETERMINISTIC_VERSION = "deterministic-v1"
MODEL_CALL_ACTION = "supervise.model_call"
MAX_CLAIMS = 20


class HostCallError(Exception):
    """Butler.app refused or could not run the model call (consent off, budget, timeout, invalid output)."""


HostCall = Callable[[str, dict[str, Any]], dict[str, Any]]


@dataclass(frozen=True)
class ReflectionOutcome:
    result: ReflectResult
    reflection: Reflection | None = None
    findings: tuple[Finding, ...] = ()
    grounding: Grounded | None = None
    checks: tuple[CheckResult, ...] = ()
    proposals: tuple[ImprovementProposal, ...] = ()


class Reflector:
    def __init__(self, store: Store, policy: SupervisorPolicy, mode: str, host_call: HostCall | None,
                 clock: Clock = system_clock) -> None:
        self._store = store
        self._policy = policy
        self._mode = mode
        self._host_call = host_call
        self._clock = clock
        self._records = RecordStore(store, clock)

    # --- gates -----------------------------------------------------------------------------------------------

    def last_reflection(self, session_id: str) -> tuple[str, int] | None:
        table = TABLES["reflections"]
        with self._store.engine.connect() as connection:
            row = connection.execute(select(table.c.reflection_id, table.c.created_at_us)
                                     .where(table.c.scope_id == session_id)
                                     .order_by(table.c.created_at_us.desc()).limit(1)).first()
        return None if row is None else (row.reflection_id, row.created_at_us)

    def calls_today(self) -> int:
        day = from_us(self._clock()).date().isoformat()
        audit = TABLES["audit_events"]
        with self._store.engine.connect() as connection:
            return connection.execute(select(func.count()).select_from(audit).where(
                audit.c.action == MODEL_CALL_ACTION, audit.c.occurred_at.like(f"{day}%"))).scalar_one()

    def _deferral(self, session_id: str) -> tuple[str | None, list[EventView]]:
        if not self._policy.allows(self._mode, "write_reflections", "write_findings", "write_supervisor_memory"):
            return "mode", []
        last = self.last_reflection(session_id)
        events = session_events(self._store, session_id)
        if not events:
            return "no_events", []
        if last is not None:
            if self._clock() - last[1] < self._policy.reflection_min_interval_minutes * 60_000_000:
                return "interval", []
            if all(to_us(e.occurred_at) <= last[1] for e in events):
                return "no_events", []
        if self._model_allowed() and self.calls_today() >= self._policy.supervise_calls_per_day:
            return "budget", []
        return None, events

    def _model_allowed(self) -> bool:
        return self._host_call is not None and self._policy.allows(self._mode, "model_call")

    # --- reflection ------------------------------------------------------------------------------------------

    def reflect(self, session_id: str) -> ReflectionOutcome:
        reason, events = self._deferral(session_id)
        if reason is not None:
            return ReflectionOutcome(ReflectResult(deferred_reason=reason))
        now = from_us(self._clock())
        reflection_id = "rfl-" + hashlib.sha256(f"{session_id}|{self._clock()}".encode()).hexdigest()[:24]
        checks = run_checks(session_id, events)
        bundle = EvidenceBundle(session_id, tuple(events), tuple(c.for_model() for c in checks),
                                self._prior_knowledge(checks))
        evidence = bundle.evidence(tuple(c.evidence for c in checks))
        grounded, model = self._ask_model(bundle, reflection_id, session_id, {e.evidence_id for e in evidence})
        versions = {"detectors": "detectors-v1", "generator": PROMPT_VERSION if grounded else DETERMINISTIC_VERSION}
        if model:
            versions["model"] = model
        claims = dict(grounded.claims) if grounded else {}
        claims["observations"] = (*_check_claims(checks), *claims.get("observations", ()))[:MAX_CLAIMS]
        reflection = Reflection(
            reflection_id=reflection_id, scope="session", scope_id=session_id,
            workspace_id=self._store.workspace_id, created_at=now,
            generator_version=versions["generator"], inspected_versions=versions, evidence=evidence,
            status="accepted", **{name: tuple(items)[:MAX_CLAIMS] for name, items in claims.items()})
        self._records.save(reflection, correlation_id=session_id)
        book = FindingBook(self._store, self._records)
        findings = tuple(f for c in checks if (f := book.record(c, reflection_id, bundle.events, versions, now)))
        self._records.save(_episodic_memory(reflection, findings), correlation_id=session_id)
        proposals = Improver(self._store, self._policy, self._mode, self._clock).after_reflection(findings)
        return ReflectionOutcome(ReflectResult(reflection_id=reflection_id), reflection, findings, grounded, checks,
                                 proposals)

    def _prior_knowledge(self, checks: tuple[CheckResult, ...]) -> tuple[dict[str, Any], ...]:
        """What the Supervisor already believes about these patterns (its own memory, never product memory)."""
        fired = [c.detector for c in checks if c.fired]
        query = " ".join(f"{d.name.replace('_', ' ')} {d.category} {d.component}" for d in fired)
        hits = search(self._store, query, types=(MemoryType.SEMANTIC, MemoryType.HYPOTHESIS, MemoryType.PROCEDURAL),
                      clock=self._clock) if query else []
        return tuple({"memory_id": h.memory_id, "type": h.memory_type, "status": h.epistemic_status,
                      "title": h.title, "summary": h.summary, "confidence": h.confidence} for h in hits)

    def _ask_model(self, bundle: EvidenceBundle, reflection_id: str, session_id: str,
                   known: set[str]) -> tuple[Grounded | None, str | None]:
        if not self._model_allowed():
            return None, None
        with self._store.engine.begin() as connection:  # counted before the call: failures spend budget too
            AuditLog(self._store, self._clock).append(
                connection, actor_id="supervisor", actor_type=ActorType.SUPERVISOR, action=MODEL_CALL_ACTION,
                target_type="reflections", target_id=reflection_id, correlation_id=session_id,
                reason="budgeted call, recorded before it is made")
        try:
            assert self._host_call is not None
            result = self._host_call("host.model.generate", {"profile": PROFILE, "evidence": bundle.for_model(),
                                                             "response_schema": OUTPUT_SCHEMA})
        except HostCallError:
            return None, None
        return ground(result.get("output"), known), result.get("model")


def _check_claims(checks: tuple[CheckResult, ...]) -> tuple[Claim, ...]:
    """Fired checks are observations in their own right, cited to the check itself."""
    return tuple(Claim(text=f"{c.detector.description} ({c.count} of {c.total}).",
                       epistemic_status=EpistemicStatus.OBSERVED, evidence_ids=(c.evidence.evidence_id,))
                 for c in checks if c.fired)


def _episodic_memory(reflection: Reflection, findings: tuple[Finding, ...]) -> SupervisorMemoryRecord:
    lines = [c.text for c in (*reflection.observations, *reflection.failures)][:6]
    summary = " ".join(lines) or "No failure pattern was found in this session."
    return SupervisorMemoryRecord(
        memory_id="mem-" + reflection.reflection_id, workspace_id=reflection.workspace_id,
        memory_type=MemoryType.EPISODIC, epistemic_status=EpistemicStatus.OBSERVED,
        title=f"Session reflection: {len(findings)} pattern(s) recorded", summary=summary[:2000],
        confidence=0.6 if reflection.generator_version == PROMPT_VERSION else 0.5,
        confidence_rationale="Episode summary built from grounded claims and deterministic checks.",
        evidence=reflection.evidence[:20], source_record=SourceRecord(record_type="reflection",
                                                                      record_id=reflection.reflection_id),
        inspected_versions=dict(reflection.inspected_versions), created_at=reflection.created_at)
