"""The Supervisor's daily model-call budget (policy `superviseCallsPerDay`), shared by every caller.

Session reflection (S5) and the memory agent (ADR-0027) spend the same budget. A call is counted in the audit log
*before* it is made, so a failed or timed-out call still spends budget and a crash cannot hide calls. Callers ask
`available()` first, then `spend(...)` immediately before calling `host.model.generate`.
"""

from __future__ import annotations

from sqlalchemy import func, select

from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.domain.primitives import ActorType
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.clock import Clock, from_us, system_clock
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.schema import TABLES

MODEL_CALL_ACTION = "supervise.model_call"


class ModelBudget:
    def __init__(self, store: Store, policy: SupervisorPolicy, mode: str, clock: Clock = system_clock) -> None:
        self._store = store
        self._policy = policy
        self._mode = mode
        self._clock = clock

    def calls_today(self) -> int:
        """Calls recorded on the current UTC day, by every caller."""
        day = from_us(self._clock()).date().isoformat()
        audit = TABLES["audit_events"]
        with self._store.engine.connect() as connection:
            return connection.execute(select(func.count()).select_from(audit).where(
                audit.c.action == MODEL_CALL_ACTION, audit.c.occurred_at.like(f"{day}%"))).scalar_one()

    @property
    def allowed(self) -> bool:
        """The mode lets the Supervisor call a model at all."""
        return self._policy.allows(self._mode, "model_call")

    def available(self) -> bool:
        return self.allowed and self.calls_today() < self._policy.supervise_calls_per_day

    def spend(self, *, target_type: str, target_id: str, correlation_id: str, reason: str) -> None:
        """Record one call before making it (in its own transaction, so it survives the call failing)."""
        with self._store.engine.begin() as connection:
            AuditLog(self._store, self._clock).append(
                connection, actor_id="supervisor", actor_type=ActorType.SUPERVISOR, action=MODEL_CALL_ACTION,
                target_type=target_type, target_id=target_id, correlation_id=correlation_id, reason=reason)
