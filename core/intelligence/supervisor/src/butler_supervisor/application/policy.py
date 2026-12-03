"""The parts of `docs/supervisor/policy.json` the Supervisor enforces on itself: what each mode allows, budgets,
approval lifetimes and post-promotion guardrails.

The file is human-owned and its hash is pinned by Butler.app (checked at hello). Defaults equal the shipped
policy, so tests and a missing file behave like production; an unknown mode allows nothing.
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

DEFAULT_MODES: dict[str, frozenset[str]] = {
    "observe": frozenset({"ingest_events", "read_supervisor_data"}),
    "reflect": frozenset({"ingest_events", "read_supervisor_data", "write_reflections", "write_findings",
                          "write_supervisor_memory", "model_call", "create_proposals"}),
}
DEFAULT_MODES["experiment"] = DEFAULT_MODES["reflect"] | {"run_experiments"}
DEFAULT_MODES["governed_improvement"] = DEFAULT_MODES["experiment"] | {"request_approval", "request_rollback"}


@dataclass(frozen=True)
class GuardrailSpec:
    metric: str
    comparator: str  # max_increase_abs | max_increase_ratio | max_value
    threshold: float
    window_turns: int


def _guard(metric: str, comparator: str, threshold: float) -> GuardrailSpec:
    return GuardrailSpec(metric, comparator, threshold, 50)


DEFAULT_GUARDRAILS: dict[str, tuple[GuardrailSpec, ...]] = {
    "bundle.low": (_guard("error_rate", "max_increase_abs", 0.02),
                   _guard("low_confidence_rate", "max_increase_abs", 0.1)),
    "bundle.routing": (_guard("error_rate", "max_increase_abs", 0.02),
                       _guard("p95_first_event_ms", "max_increase_ratio", 0.25),
                       _guard("cost_micros_per_turn", "max_increase_ratio", 0.5),
                       _guard("retry_rate", "max_increase_abs", 0.05)),
    "bundle.prompt_select": (_guard("error_rate", "max_increase_abs", 0.02),
                             _guard("card_invalid_rate", "max_increase_abs", 0.05),
                             _guard("retry_rate", "max_increase_abs", 0.05)),
}
DEFAULT_REFUSED_AREAS = ("privacy", "consent", "credentials", "sensitivity_rules", "guardrails", "approval_classes",
                         "audit_retention", "policy")
DEFAULT_TTL_HOURS = {"bundle.low": 24, "bundle.routing": 24, "bundle.prompt_select": 24, "memory.lifecycle": 24,
                     "repo": 168}


@dataclass(frozen=True)
class SupervisorPolicy:
    modes: dict[str, frozenset[str]] = field(default_factory=lambda: dict(DEFAULT_MODES))
    supervise_calls_per_day: int = 20
    reflection_min_interval_minutes: int = 30
    experiment_cases_max: int = 500
    experiment_timeout_seconds: int = 300
    ttl_hours: dict[str, int] = field(default_factory=lambda: dict(DEFAULT_TTL_HOURS))
    guardrails_by_class: dict[str, tuple[GuardrailSpec, ...]] = field(default_factory=lambda: dict(DEFAULT_GUARDRAILS))
    refused_change_areas: tuple[str, ...] = DEFAULT_REFUSED_AREAS

    def allows(self, mode: str, *operations: str) -> bool:
        allowed = self.modes.get(mode, frozenset())
        return all(op in allowed for op in operations)

    def approval_ttl_hours(self, approval_class: str) -> int:
        return self.ttl_hours.get(approval_class, 24)

    def guardrails(self, approval_class: str) -> tuple[GuardrailSpec, ...]:
        return self.guardrails_by_class.get(approval_class, ())

    @classmethod
    def load(cls, path: Path | None) -> SupervisorPolicy:
        if path is None:
            return cls()
        data = json.loads(path.read_text(encoding="utf-8"))
        modes = {name: frozenset(spec.get("allowed", ())) for name, spec in data.get("modes", {}).items()}
        budgets = data.get("budgets", {})
        classes: dict[str, Any] = data.get("approvalClasses", {})
        refused = tuple(data.get("refusedChangeAreas", DEFAULT_REFUSED_AREAS))
        return cls(modes=modes or dict(DEFAULT_MODES), refused_change_areas=refused,
                   supervise_calls_per_day=int(budgets.get("superviseCallsPerDay", 20)),
                   reflection_min_interval_minutes=int(budgets.get("reflectionMinIntervalMinutes", 30)),
                   experiment_cases_max=int(budgets.get("experimentCasesMax", 500)),
                   experiment_timeout_seconds=int(budgets.get("experimentTimeoutSeconds", 300)),
                   ttl_hours={name: int(spec.get("approvalTtlHours", 24)) for name, spec in classes.items()}
                   or dict(DEFAULT_TTL_HOURS),
                   guardrails_by_class={name: tuple(GuardrailSpec(g["metric"], g["comparator"], float(g["threshold"]),
                                                                  int(g["windowTurns"]))
                                                    for g in spec.get("guardrails", ()))
                                        for name, spec in classes.items()} if classes else dict(DEFAULT_GUARDRAILS))
