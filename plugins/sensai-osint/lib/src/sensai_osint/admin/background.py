"""Quiet background collection: watch targets, due-cycle evaluation, and cycles that never prompt.

Background cycles use an approver that never approves, so anything grey becomes a pending decision in the admin's
queue instead of an interruption; hard limits are denied as always. Only organisation and infrastructure targets
may run on their own; person targets are admin-initiated, inside a case with a lawful basis.
"""

from __future__ import annotations

import json
import uuid
from dataclasses import dataclass
from datetime import timedelta

from sensai_osint.admin.triggers import Signals, Verdict, decide
from sensai_osint.engine import Engine, StepOutcome
from sensai_osint.models import EntityRef
from sensai_osint.playbooks import load_all

DAILY_CYCLE_BUDGET = 12
DAY_S = 86_400


class NeverApprove:
    """Background runs never approve anything: grey steps queue for the admin."""

    def confirm(self, reason: str) -> str | None:
        return None


@dataclass(frozen=True)
class CycleResult:
    cycle_id: str
    watch_id: str
    reason: str
    outcomes: tuple[StepOutcome, ...]

    def summary(self) -> dict[str, object]:
        counts = {k: sum(1 for o in self.outcomes if o.outcome == k) for k in ("ran", "paused", "denied", "failed",
                                                                                 "missing_tool")}
        return {"cycle_id": self.cycle_id, "watch_id": self.watch_id, "reason": self.reason, **counts,
                "new_entities": sum(o.new_entities for o in self.outcomes)}


class Background:
    def __init__(self, engine: Engine, daily_budget: int = DAILY_CYCLE_BUDGET) -> None:
        self.engine = engine
        self.db = engine.store.db
        self.clock = engine.store.clock
        self.daily_budget = daily_budget

    def add_watch(self, case_id: str, entity: EntityRef, playbook: str, refresh_days: int, admin_id: str) -> str:
        case = self.engine.store.case(case_id)
        books = load_all()
        if playbook not in books or case.spec.subject_kind not in books[playbook].subjects:
            raise ValueError(f"playbook {playbook} does not fit a {case.spec.subject_kind.value} case")
        stored = self.engine.store.find_entity(case_id, entity)
        if stored is None:
            raise KeyError("the watch target must be one of the case's entities")
        auto = case.spec.subject_kind.value in {"organisation", "infrastructure"}
        watch_id = f"watch-{uuid.uuid4().hex[:10]}"
        with self.db.transaction():
            self.db.execute("INSERT INTO watches (watch_id, case_id, entity_key, subject_kind, playbook, auto,"
                            " refresh_days, added_by, added_at) VALUES (%s, %s, %s, %s, %s, %s, %s, %s, %s)",
                            (watch_id, case_id, stored.key, case.spec.subject_kind.value, playbook, auto,
                             refresh_days, admin_id, self.clock()))
            self.engine.store.audit(admin_id, "watch.added", case_id, f"{playbook}, auto={auto}")
        return watch_id

    def note_mention(self, watch_id: str) -> None:
        """Butler saw the watched entity again (shape-only signal; no content)."""
        with self.db.transaction():
            self.db.execute("UPDATE watches SET mentions = mentions + 1 WHERE watch_id = %s", (watch_id,))

    def signals(self, watch_id: str) -> Signals:
        row = self.db.execute("SELECT subject_kind, auto, refresh_days, mentions, case_id FROM watches"
                              " WHERE watch_id = %s", (watch_id,)).fetchone()
        if row is None:
            raise KeyError(f"no watch {watch_id}")
        kind, auto, refresh, mentions, case_id = row
        last = self.db.execute("SELECT finished_at, new_entities FROM cycles WHERE watch_id = %s AND finished_at IS"
                               " NOT NULL ORDER BY finished_at DESC LIMIT 1", (watch_id,)).fetchone()
        now = self.clock()
        failed = self.db.execute("SELECT count(*) FROM runs WHERE case_id = %s AND outcome = 'failed'"
                                 " AND started_at >= %s", (case_id, last[0] if last else now)).fetchone()[0]
        today = self.db.execute("SELECT count(*) FROM cycles WHERE started_at >= %s",
                                (now - timedelta(days=1),)).fetchone()[0]
        pending = self.db.execute("SELECT count(*) FROM pauses WHERE case_id = %s AND status = 'pending'",
                                  (case_id,)).fetchone()[0]
        return Signals(subject_kind=kind, auto=auto,
                       days_since_last_cycle=(now - last[0]).total_seconds() / DAY_S if last else None,
                       refresh_days=refresh, last_cycle_new_entities=last[1] if last else 0,
                       mentions_since_last_cycle=mentions, pending_decisions=pending, cycles_today=today,
                       daily_cycle_budget=self.daily_budget, last_cycle_failed_steps=failed)

    def evaluate(self, watch_id: str, source: str = "policy", verdict: Verdict | None = None) -> Verdict:
        """Record a trigger decision (from the policy, or one the Supervisor proposes) with its signals."""
        signals = self.signals(watch_id)
        verdict = verdict or decide(signals)
        with self.db.transaction():
            self.db.execute("INSERT INTO trigger_decisions (decision_id, watch_id, decided_at, source, decision,"
                            " reason, signals) VALUES (%s, %s, %s, %s, %s, %s, %s)",
                            (f"dec-{uuid.uuid4().hex[:12]}", watch_id, self.clock(), source, verdict.decision,
                             verdict.reason, json.dumps(signals.as_dict())))
        return verdict

    def due(self) -> list[tuple[str, Verdict]]:
        watches = [r[0] for r in self.db.execute("SELECT watch_id FROM watches ORDER BY added_at").fetchall()]
        return [(w, v) for w in watches if (v := self.evaluate(w)).decision == "trigger"]

    def run_cycle(self, watch_id: str, reason: str, triggered_by: str = "policy") -> CycleResult:
        row = self.db.execute("SELECT case_id, playbook FROM watches WHERE watch_id = %s", (watch_id,)).fetchone()
        if row is None:
            raise KeyError(f"no watch {watch_id}")
        case_id, playbook = row
        cycle_id = f"cycle-{uuid.uuid4().hex[:10]}"
        with self.db.transaction():
            self.db.execute("INSERT INTO cycles (cycle_id, watch_id, triggered_by, reason, started_at)"
                            " VALUES (%s, %s, %s, %s, %s)", (cycle_id, watch_id, triggered_by, reason, self.clock()))
        approver, self.engine.approver = self.engine.approver, NeverApprove()
        try:
            outcomes = tuple(o for stage in load_all()[playbook].stages
                             for o in self.engine.pivot(case_id, stage.skill, stage.max_steps))
        finally:
            self.engine.approver = approver
        result = CycleResult(cycle_id, watch_id, reason, outcomes)
        summary = result.summary()
        with self.db.transaction():
            self.db.execute("UPDATE cycles SET finished_at = %s, steps = %s, new_entities = %s, paused = %s,"
                            " denied = %s WHERE cycle_id = %s",
                            (self.clock(), len(outcomes), summary["new_entities"], summary["paused"],
                             summary["denied"], cycle_id))
            self.db.execute("UPDATE watches SET mentions = 0 WHERE watch_id = %s", (watch_id,))
            self.engine.store.audit("background", "cycle.finished", case_id,
                                    f"{reason}: {len(outcomes)} steps, {summary['new_entities']} new")
        return result

    def run_due(self) -> list[dict[str, object]]:
        return [self.run_cycle(watch_id, verdict.reason).summary() for watch_id, verdict in self.due()]
