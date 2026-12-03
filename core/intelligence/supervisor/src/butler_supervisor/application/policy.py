"""The parts of `docs/supervisor/policy.json` the Supervisor enforces on itself: what each mode allows, and budgets.

The file is human-owned and its hash is pinned by Butler.app (checked at hello). Defaults equal the shipped
policy, so tests and a missing file behave like production; an unknown mode allows nothing.
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from pathlib import Path

DEFAULT_MODES: dict[str, frozenset[str]] = {
    "observe": frozenset({"ingest_events", "read_supervisor_data"}),
    "reflect": frozenset({"ingest_events", "read_supervisor_data", "write_reflections", "write_findings",
                          "write_supervisor_memory", "model_call", "create_proposals"}),
}
DEFAULT_MODES["experiment"] = DEFAULT_MODES["reflect"] | {"run_experiments"}
DEFAULT_MODES["governed_improvement"] = DEFAULT_MODES["experiment"] | {"request_approval", "request_rollback"}


@dataclass(frozen=True)
class SupervisorPolicy:
    modes: dict[str, frozenset[str]] = field(default_factory=lambda: dict(DEFAULT_MODES))
    supervise_calls_per_day: int = 20
    reflection_min_interval_minutes: int = 30
    experiment_cases_max: int = 500
    experiment_timeout_seconds: int = 300

    def allows(self, mode: str, *operations: str) -> bool:
        allowed = self.modes.get(mode, frozenset())
        return all(op in allowed for op in operations)

    @classmethod
    def load(cls, path: Path | None) -> SupervisorPolicy:
        if path is None:
            return cls()
        data = json.loads(path.read_text(encoding="utf-8"))
        modes = {name: frozenset(spec.get("allowed", ())) for name, spec in data.get("modes", {}).items()}
        budgets = data.get("budgets", {})
        return cls(modes=modes or dict(DEFAULT_MODES),
                   supervise_calls_per_day=int(budgets.get("superviseCallsPerDay", 20)),
                   reflection_min_interval_minutes=int(budgets.get("reflectionMinIntervalMinutes", 30)),
                   experiment_cases_max=int(budgets.get("experimentCasesMax", 500)),
                   experiment_timeout_seconds=int(budgets.get("experimentTimeoutSeconds", 300)))
