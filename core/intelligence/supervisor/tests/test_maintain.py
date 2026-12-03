"""The prune cycle: governed retention, then the memory loops that are due, each run recorded and audited."""

from __future__ import annotations

from sqlalchemy import text

import factories as f
from butler_supervisor.domain.loops import DAY_US, PHASE_PERIOD_US, MemoryLoop
from butler_supervisor.domain.reflections import Reflection
from butler_supervisor.maintenance.maintain import LoopContext, maintain
from butler_supervisor.storage.audit import AuditLog
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.loop_runs import LoopRuns
from butler_supervisor.storage.records import RecordStore

calls: list[MemoryLoop] = []


def _recorder(loop: MemoryLoop):
    def run(ctx: LoopContext) -> dict[str, int]:
        calls.append(loop)
        assert ctx.now_us > 0 and ctx.run_id.startswith("loop-")
        return {"touched": 1}
    return run


def _boom(ctx: LoopContext) -> dict[str, int]:
    raise RuntimeError("secret detail that must not be stored")


FAKES = {loop: _recorder(loop) for loop in MemoryLoop}


class Clock:
    def __init__(self, now: int) -> None:
        self.now = now

    def __call__(self) -> int:
        self.now += 1
        return self.now


def _session_reflection(store: Store, clock, reflection_id: str = "refl-1") -> None:
    body = f.reflection() | {"reflection_id": reflection_id, "scope": "session", "scope_id": f"s-{reflection_id}"}
    RecordStore(store, clock).save(Reflection.model_validate(body))


def test_first_prune_runs_fast_and_skips_the_rest_with_next_due(store: Store) -> None:
    calls.clear()
    clock = Clock(100 * DAY_US)
    report = maintain(store, clock=clock, loops=FAKES)
    assert calls == [MemoryLoop.FAST]
    by = {r.loop: r for r in report.runs}
    assert by[MemoryLoop.FAST].status == "completed" and by[MemoryLoop.FAST].counts == {"touched": 1}
    assert by[MemoryLoop.SESSION].status == "skipped" and by[MemoryLoop.SESSION].next_due_us is None
    assert by[MemoryLoop.PHASE].status == "skipped"
    assert by[MemoryLoop.PHASE].next_due_us == report.started_at_us + PHASE_PERIOD_US  # anchored to the first prune
    assert report.purged_events == 0
    assert len(LoopRuns(store).recent()) == 3  # skips are recorded too


def test_session_loop_runs_once_per_new_session_reflection(store: Store) -> None:
    calls.clear()
    clock = Clock(100 * DAY_US)
    maintain(store, clock=clock, loops=FAKES)
    _session_reflection(store, clock)
    calls.clear()
    report = maintain(store, clock=clock, loops=FAKES)
    assert calls == [MemoryLoop.FAST, MemoryLoop.SESSION]
    assert "1 session(s) ended" in {r.loop: r for r in report.runs}[MemoryLoop.SESSION].reason
    calls.clear()
    maintain(store, clock=clock, loops=FAKES)
    assert calls == [MemoryLoop.FAST]  # that session was already handled


def test_phase_loop_runs_after_its_period_or_at_a_milestone(store: Store) -> None:
    clock = Clock(100 * DAY_US)
    maintain(store, clock=clock, loops=FAKES)
    calls.clear()
    maintain(store, clock=clock, loops=FAKES, milestone=True)
    assert calls == [MemoryLoop.FAST, MemoryLoop.PHASE]
    calls.clear()
    clock.now += DAY_US
    maintain(store, clock=clock, loops=FAKES)
    assert MemoryLoop.PHASE not in calls
    calls.clear()
    clock.now += PHASE_PERIOD_US
    maintain(store, clock=clock, loops=FAKES)
    assert MemoryLoop.PHASE in calls


def test_a_failing_loop_is_recorded_without_detail_and_the_rest_still_run(store: Store) -> None:
    calls.clear()
    clock = Clock(100 * DAY_US)
    report = maintain(store, clock=clock, loops={**FAKES, MemoryLoop.FAST: _boom}, milestone=True)
    by = {r.loop: r for r in report.runs}
    assert by[MemoryLoop.FAST].status == "failed" and by[MemoryLoop.FAST].reason == "RuntimeError"
    assert calls == [MemoryLoop.PHASE]
    with store.engine.connect() as connection:
        stored = connection.execute(text("SELECT group_concat(reason) FROM loop_runs")).scalar()
    assert "secret" not in stored


def test_cli_maintain_and_loops(tmp_path, monkeypatch, capsys) -> None:
    import base64
    import io
    import json
    import os

    from butler_supervisor import cli

    key_b64 = base64.b64encode(os.urandom(32)).decode()

    def run(*args: str) -> tuple[int, object]:
        monkeypatch.setattr("sys.stdin", io.StringIO(key_b64 + "\n"))
        code = cli.main(["--dir", str(tmp_path / "s"), "--key-from", "stdin", *args])
        out = capsys.readouterr().out
        return code, json.loads(out) if out.strip() else None

    code, report = run("maintain", "--milestone")
    assert code == 0 and {x["loop"] for x in report["loops"]} == {"fast", "session", "phase"}
    code, loops = run("loops")
    assert code == 0 and {x["loop"] for x in loops["recent"]} == {"fast", "session", "phase"}
    assert set(loops["next_due_us"]) == {"fast", "session", "phase"}
    monkeypatch.setattr("sys.stdin", io.StringIO(key_b64 + "\n"))
    assert cli.main(["--store", "app", "--dir", str(tmp_path / "s"), "--key-from", "stdin", "maintain"]) == 2


def test_every_prune_step_is_audited_and_the_chain_holds(store: Store) -> None:
    clock = Clock(100 * DAY_US)
    maintain(store, clock=clock, loops=FAKES)
    with store.engine.connect() as connection:
        actions = [r[0] for r in connection.execute(text("SELECT action FROM audit_events ORDER BY sequence"))]
    assert actions[:1] == ["retention.purged"]
    assert actions.count("loop_runs.completed") == 1 and actions.count("loop_runs.skipped") == 2
    assert AuditLog(store).verify().ok
