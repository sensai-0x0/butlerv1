"""The shared model-call budget: every caller counts against superviseCallsPerDay, before the call."""

from __future__ import annotations

from datetime import UTC, datetime

from butler_supervisor.application.budget import MODEL_CALL_ACTION, ModelBudget
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.reflect import Reflector
from butler_supervisor.storage.clock import to_us
from butler_supervisor.storage.database import Store


class Clock:
    def __init__(self, at: datetime) -> None:
        self.now = to_us(at)

    def __call__(self) -> int:
        self.now += 1_000
        return self.now


def test_budget_is_shared_and_daily(store: Store) -> None:
    clock = Clock(datetime(2026, 12, 3, 23, 59, tzinfo=UTC))
    policy = SupervisorPolicy(supervise_calls_per_day=2)
    reflect, memory = ModelBudget(store, policy, "reflect", clock), ModelBudget(store, policy, "reflect", clock)
    assert reflect.available() and MODEL_CALL_ACTION == "supervise.model_call"
    reflect.spend(target_type="reflections", target_id="rfl-1", correlation_id="s", reason="reflection")
    memory.spend(target_type="supervisor_memory", target_id="mem-1", correlation_id="phase", reason="memory judge")
    assert memory.calls_today() == 2 and not reflect.available()  # one budget, whoever spends it
    assert Reflector(store, policy, "reflect", None, clock).calls_today() == 2
    clock.now += to_us(datetime(2026, 12, 4, tzinfo=UTC)) - to_us(datetime(2026, 12, 3, tzinfo=UTC))
    assert reflect.available() and reflect.calls_today() == 0  # a new UTC day
    assert not ModelBudget(store, policy, "observe", clock).available()  # observe never calls a model
