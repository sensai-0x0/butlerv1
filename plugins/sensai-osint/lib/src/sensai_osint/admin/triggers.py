"""When should a collection cycle run? A deterministic baseline policy over shape-only signals.

This is also the benchmark for the Supervisor: `evals/collection_triggers.jsonl` labels situations with the
expected decision, and any reasoner (this policy, or the Supervisor's model-assisted reasoning) is scored against
it. Signals carry ages, counts and flags only, never entity values, so the Supervisor may see them.
"""

from __future__ import annotations

from dataclasses import asdict, dataclass
from typing import Literal

Decision = Literal["trigger", "wait", "needs_admin"]
AUTO_KINDS = frozenset({"organisation", "infrastructure"})
HIGH_YIELD = 5  # new entities in the last cycle that justify a faster refresh
FAST_REFRESH_DAYS = 2
INTEREST_MENTIONS = 3
INTEREST_MIN_AGE_DAYS = 1.0
MAX_PENDING = 3


@dataclass(frozen=True)
class Signals:
    subject_kind: str
    auto: bool
    days_since_last_cycle: float | None  # None = never collected
    refresh_days: int
    last_cycle_new_entities: int
    mentions_since_last_cycle: int
    pending_decisions: int
    cycles_today: int
    daily_cycle_budget: int
    last_cycle_failed_steps: int = 0

    def as_dict(self) -> dict[str, object]:
        return asdict(self)


@dataclass(frozen=True)
class Verdict:
    decision: Decision
    reason: str


def decide(s: Signals) -> Verdict:
    """Order matters: authority first, then the admin's backlog, then cost, then value."""
    if s.subject_kind not in AUTO_KINDS or not s.auto:
        return Verdict("needs_admin", "background cycles never start on their own for this target")
    if s.pending_decisions >= MAX_PENDING:
        return Verdict("wait", "waiting_on_admin")
    if s.cycles_today >= s.daily_cycle_budget:
        return Verdict("wait", "daily_budget_used")
    if s.days_since_last_cycle is None:
        return Verdict("trigger", "first_collection")
    if s.last_cycle_failed_steps > 0 and s.days_since_last_cycle >= 1:
        return Verdict("trigger", "retry_after_failures")
    refresh = FAST_REFRESH_DAYS if s.last_cycle_new_entities >= HIGH_YIELD else s.refresh_days
    if s.days_since_last_cycle >= refresh:
        return Verdict("trigger", "fast_refresh_after_high_yield" if refresh == FAST_REFRESH_DAYS else "stale")
    if s.mentions_since_last_cycle >= INTEREST_MENTIONS and s.days_since_last_cycle >= INTEREST_MIN_AGE_DAYS:
        return Verdict("trigger", "renewed_interest")
    return Verdict("wait", "fresh")
