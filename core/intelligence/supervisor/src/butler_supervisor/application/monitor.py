"""Post-promotion monitoring (S7): did the promoted bundle stay within the guardrails fixed when it was approved?

The guardrails are the pinned policy's for the proposal's approval class as they stood when the person approved
(kept with the approval, ADR-0022); a later policy change does not move them, and the Supervisor cannot change them.
The window after the deployment is compared with the same number of turns before it. A breach is audited once and,
where the mode allows `request_rollback`, Butler.app is asked to roll back (it was pre-authorised at approval);
Swift performs the rollback and records it. A full window without a breach accepts the promotion.
"""

from __future__ import annotations

import json
from dataclasses import dataclass
from typing import Any

from sqlalchemy import select

from butler_supervisor.application.governance import Governance
from butler_supervisor.application.policy import GuardrailSpec, SupervisorPolicy
from butler_supervisor.application.reflect import HostCall, HostCallError
from butler_supervisor.domain.primitives import ActorType
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.clock import Clock, system_clock, to_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.schema import TABLES

BREACH_ACTION = "guardrail.breached"
ROLLBACK_REQUESTED_ACTION = "guardrail.rollback_requested"
NO_KEY = b"\x00" * 32  # monitoring only reads governance records; it never verifies or creates approvals


@dataclass(frozen=True)
class Verdict:
    status: str  # none | pending | healthy | breach
    deployment_id: str | None = None
    metric: str | None = None
    observed: float = 0.0
    threshold: float = 0.0
    window_turns: int = 0
    rollback_requested: bool = False


def _p95(values: list[float]) -> float:
    if not values:
        return 0.0
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, round(0.95 * (len(ordered) - 1)))]


def metrics(events: list[tuple[str, dict[str, Any]]]) -> dict[str, float | None]:
    calls = [p for t, p in events if t == "model.call"]
    cards = [p for t, p in events if t == "turn.reflection"]
    retries = [p for t, p in events if t == "user.correction" and p.get("kind") in {"retry", "larger_model"}]
    firsts = [float(p["first_event_ms"]) for p in calls if p.get("first_event_ms") is not None]

    def share(items: list[dict[str, Any]], test: Any) -> float | None:
        return sum(1 for i in items if test(i)) / len(items) if items else None

    return {
        "error_rate": share(calls, lambda p: p.get("outcome") in {"error", "timeout"}),
        "card_invalid_rate": share(cards, lambda p: p.get("card_status") in {"invalid", "timeout", "error"}),
        "low_confidence_rate": share(cards, lambda p: p.get("confidence") == "low"),
        "p95_first_event_ms": _p95(firsts) if firsts else None,
        "retry_rate": len(retries) / len(calls) if calls else None,
        "cost_micros_per_turn": sum(p.get("cost_micros_usd") or 0 for p in calls) / len(calls) if calls else None,
    }


def breached(rule: GuardrailSpec, before: float | None, after: float | None) -> bool:
    if after is None:
        return False
    if rule.comparator == "max_value":
        return after > rule.threshold
    if before is None:
        return False  # nothing to compare with: no verdict on this metric
    if rule.comparator == "max_increase_abs":
        return after - before > rule.threshold
    return before > 0 and (after - before) / before > rule.threshold


class Monitor:
    def __init__(self, store: Store, policy: SupervisorPolicy, mode: str, host_call: HostCall | None,
                 clock: Clock = system_clock) -> None:
        self._store = store
        self._policy = policy
        self._mode = mode
        self._host_call = host_call
        self._clock = clock
        self._governance = Governance(store, policy, NO_KEY, clock)

    def _events(self, after_us: int | None, before_us: int | None, turns: int) -> list[tuple[str, dict[str, Any]]]:
        """`turns` model calls on one side of the deployment, and every other event in the same span."""
        table = TABLES["supervisor_events"]
        kinds = ("model.call", "turn.reflection", "user.correction")
        query = select(table.c.event_id, table.c.event_type, table.c.occurred_at_us, table.c.payload_sealed).where(
            table.c.event_type.in_(kinds))
        if after_us is not None:
            query = query.where(table.c.occurred_at_us >= after_us).order_by(table.c.occurred_at_us)
        else:
            query = query.where(table.c.occurred_at_us < before_us).order_by(table.c.occurred_at_us.desc())
        out, calls = [], 0
        with self._store.connect() as connection:
            for row in connection.execute(query):
                if row.event_type == "model.call":
                    if calls == turns:
                        break
                    calls += 1
                payload = json.loads(self._store.sealer.open(row.payload_sealed, f"supervisor_events:{row.event_id}"))
                out.append((row.event_type, payload))
        return out

    def check(self) -> Verdict:
        promotion = self._governance.current_promotion()
        proposal = self._governance.proposals.latest(promotion.proposal_id or "") if promotion else None
        if promotion is None or proposal is None or proposal.status != "monitoring":
            return Verdict("none")
        rules = self._governance.guardrails_for(promotion.approval_id, proposal.approval_class)
        window = max((r.window_turns for r in rules), default=50)
        deployed_us = to_us(promotion.deployed_at)
        after = self._events(deployed_us, None, window)
        if sum(1 for t, _ in after if t == "model.call") < window:
            return Verdict("pending", promotion.deployment_id, window_turns=window)
        new, old = metrics(after), metrics(self._events(None, deployed_us, window))
        for rule in rules:
            if breached(rule, old[rule.metric], new[rule.metric]):
                return self._breach(promotion.deployment_id, rule, float(new[rule.metric] or 0.0), window)
        self._governance.proposals.save(self._governance.proposals_transition(proposal, "accepted", actor="supervisor"))
        return Verdict("healthy", promotion.deployment_id, window_turns=window)

    def _audited(self, connection: Any, action: str, deployment_id: str) -> bool:
        audit = TABLES["audit_events"]
        return connection.execute(select(audit.c.audit_id).where(
            audit.c.action == action, audit.c.target_id == deployment_id).limit(1)).first() is not None

    def _audit(self, connection: Any, action: str, deployment_id: str, reason: str) -> None:
        AuditLog(self._store, self._clock).append(
            connection, actor_id="supervisor", actor_type=ActorType.SUPERVISOR, action=action,
            target_type="deployment", target_id=deployment_id, correlation_id=deployment_id,
            outcome="success", reason=reason)

    def _breach(self, deployment_id: str, rule: GuardrailSpec, observed: float, window: int) -> Verdict:
        """The breach is audited once. The rollback is asked for on every check until Butler.app accepts it, so a
        request lost to a busy or restarting host is retried while the promotion is still being monitored."""
        with self._store.begin() as connection:
            if not self._audited(connection, BREACH_ACTION, deployment_id):
                reason = f"{rule.metric} {rule.comparator} {rule.threshold}"
                self._audit(connection, BREACH_ACTION, deployment_id, reason)
            accepted_before = self._audited(connection, ROLLBACK_REQUESTED_ACTION, deployment_id)
        requested = False
        if not accepted_before and self._host_call is not None and self._policy.allows(self._mode, "request_rollback"):
            try:
                result = self._host_call("host.rollback.request", {
                    "deployment_id": deployment_id, "metric": rule.metric, "observed": round(observed, 6),
                    "threshold": rule.threshold, "window_turns": window})
                requested = result.get("status") == "accepted"
            except HostCallError:
                requested = False
            if requested:
                with self._store.begin() as connection:
                    if not self._audited(connection, ROLLBACK_REQUESTED_ACTION, deployment_id):
                        self._audit(connection, ROLLBACK_REQUESTED_ACTION, deployment_id, "accepted by Butler.app")
        return Verdict("breach", deployment_id, rule.metric, observed, rule.threshold, window, requested)

