"""mem_agent in the phase epoch: Opus judges value, Sonnet drafts amendments; originals are never touched."""

from __future__ import annotations

from typing import Any

from sqlalchemy import text

import factories as f
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.reflect import HostCallError
from butler_supervisor.domain.amendments import AmendmentStatus
from butler_supervisor.domain.lifecycle import MemoryLifecycle
from butler_supervisor.domain.links import LinkRelation, MemoryLink, NodeType
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.maintenance.fast import hypothesis_id, run_fast
from butler_supervisor.maintenance.maintain import LoopContext, MemAgentHost, maintain
from butler_supervisor.maintenance.mem_agent import EDIT_PROFILE, JUDGE_PROFILE, run_mem_agent
from butler_supervisor.maintenance.phase import proposal_id
from butler_supervisor.storage.amendments import Amendments
from butler_supervisor.storage.clock import to_us
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.memory_search import search
from butler_supervisor.storage.records import RecordStore

HYP = hypothesis_id("find-1")
NEW_SUMMARY = "When a question asks how to do something, search procedural memory before semantic memory."


class Host:
    """Butler.app's host.model.generate, scripted per profile."""

    def __init__(self, judge: Any = None, edit: Any = None, fail: bool = False) -> None:
        self.judge, self.edit, self.fail = judge, edit, fail
        self.calls: list[str] = []

    def __call__(self, method: str, params: dict[str, Any]) -> dict[str, Any]:
        assert method == "host.model.generate" and params["response_schema"]
        self.calls.append(params["profile"])
        if self.fail:
            raise HostCallError("consent off")
        if params["profile"] == JUDGE_PROFILE:
            return {"output": self.judge, "model": "claude-opus-5-5"}
        return {"output": self.edit, "model": "claude-sonnet-5-5"}


def _host(host: Host, mode: str = "reflect", calls: int = 20) -> MemAgentHost:
    return MemAgentHost(host_call=host, policy=SupervisorPolicy(supervise_calls_per_day=calls), mode=mode)


def _ctx(store: Store, clock, host: MemAgentHost | None) -> LoopContext:
    return LoopContext(store=store, clock=clock, now_us=clock(), run_id="loop-test", records=RecordStore(store, clock),
                       links=MemoryLinks(store, clock), since_us=None, host=host)


def _hypothesis(store: Store, clock, status: str = "identified") -> None:
    RecordStore(store, clock).save(Finding.model_validate(f.finding() | {"status": status}))
    run_fast(_ctx(store, clock, None))


def _amend(value: float = 0.3) -> dict:
    return {"verdicts": [{"memory_id": HYP, "value": value, "action": "amend", "reason": "too vague to act on"}]}


EDIT = {"memory_id": HYP, "summary": NEW_SUMMARY, "expected_value": 0.8, "reason": "states the fix"}


def _model_calls(store: Store) -> int:
    with store.engine.connect() as connection:
        return connection.execute(text(
            "SELECT count(*) FROM audit_events WHERE action = 'supervise.model_call'")).scalar()


def test_opus_judges_sonnet_edits_and_the_amendment_overlays_the_original(store: Store, clock) -> None:
    _hypothesis(store, clock)
    host = Host(judge=_amend(), edit=EDIT)
    counts = run_mem_agent(_ctx(store, clock, _host(host)))
    assert host.calls == [JUDGE_PROFILE, EDIT_PROFILE] and _model_calls(store) == 2  # each call is budgeted
    assert counts["reviewed"] == 1 and counts["amended"] == 1
    original = RecordStore(store).latest(SupervisorMemoryRecord, HYP)
    assert original.summary == f.finding()["description"]  # the original revision is untouched
    [amendment] = Amendments(store).for_memory(HYP)
    assert amendment.status is AmendmentStatus.APPLIED and amendment.value_before == 0.3
    assert amendment.author.judge_model == "claude-opus-5-5" and amendment.author.editor_model == "claude-sonnet-5-5"
    assert [h.summary for h in search(store, "procedural memory", clock=lambda: 0)] == [NEW_SUMMARY]
    links = {(x.relation, x.source_id) for x in MemoryLinks(store).to_node(NodeType.MEMORY, HYP)}
    assert (LinkRelation.AMENDS, amendment.amendment_id) in links


def test_approved_memory_is_only_amended_with_a_person(store: Store, clock) -> None:
    records = RecordStore(store, clock)
    copy = SupervisorMemoryRecord.model_validate(f.memory_record(memory_id="sem-1"))
    records.save(copy)
    MemoryLinks(store, clock).add(MemoryLink(relation=LinkRelation.PROMOTED_TO, source_type=NodeType.MEMORY,
                                             source_id="hyp-x", target_type=NodeType.MEMORY, target_id="sem-1"))
    judge = {"verdicts": [{"memory_id": "sem-1", "value": 0.3, "action": "amend", "reason": "vague"}]}
    edit = EDIT | {"memory_id": "sem-1"}
    counts = run_mem_agent(_ctx(store, clock, _host(Host(judge=judge, edit=edit))))
    [amendment] = Amendments(store).for_memory("sem-1")
    assert amendment.status is AmendmentStatus.PROPOSED and counts["awaiting_approval"] == 1
    assert search(store, "procedural", clock=lambda: 0)[0].summary == f.memory_record()["summary"]


def test_untrusted_or_failed_model_output_changes_nothing(store: Store, clock) -> None:
    _hypothesis(store, clock)
    for host in (Host(judge={"verdicts": "nonsense"}), Host(judge=_amend(), edit={"memory_id": HYP}),
                 Host(judge=_amend(), edit=EDIT | {"memory_id": "someone-else"}), Host(fail=True)):
        run_mem_agent(_ctx(store, clock, _host(host)))
    assert Amendments(store).for_memory(HYP) == []


def test_no_host_observe_mode_or_no_budget_means_no_model_calls(store: Store, clock) -> None:
    _hypothesis(store, clock)
    assert run_mem_agent(_ctx(store, clock, None)) == {"mem_agent_skipped": 1}
    host = Host(judge=_amend(), edit=EDIT)
    assert run_mem_agent(_ctx(store, clock, _host(host, mode="observe"))) == {"mem_agent_skipped": 1}
    assert run_mem_agent(_ctx(store, clock, _host(host, calls=0)))["budget_exhausted"] == 1
    assert host.calls == []


def test_a_worse_amendment_is_withdrawn_and_the_original_returns(store: Store, clock) -> None:
    _hypothesis(store, clock)
    run_mem_agent(_ctx(store, clock, _host(Host(judge=_amend(), edit=EDIT))))
    worse = {"verdicts": [{"memory_id": HYP, "value": 0.2, "action": "keep", "reason": "the amendment hurt"}]}
    counts = run_mem_agent(_ctx(store, clock, _host(Host(judge=worse))))
    assert counts["withdrawn"] == 1
    [amendment] = Amendments(store).for_memory(HYP)
    assert amendment.status is AmendmentStatus.WITHDRAWN
    assert search(store, "procedural", clock=lambda: 0)[0].summary == f.finding()["description"]


def test_an_amendment_made_last_epoch_is_reviewed_again_this_epoch(store: Store, clock) -> None:
    _hypothesis(store, clock)
    since = clock()  # the memory itself does not change after this
    first = LoopContext(store=store, clock=clock, now_us=clock(), run_id="loop-1", records=RecordStore(store, clock),
                        links=MemoryLinks(store, clock), since_us=since, host=_host(Host(judge=_amend(), edit=EDIT)))
    assert run_mem_agent(first)["reviewed"] == 0  # untouched since the last phase
    clock.now += 86_400_000_000  # a day later the memory is amended; the memory row itself never changes
    run_mem_agent(_ctx(store, clock, _host(Host(judge=_amend(), edit=EDIT))))
    [amendment] = Amendments(store).for_memory(HYP)
    window_start = to_us(amendment.created_at) - 1  # after the memory's last revision, before the amendment
    host = Host(judge={"verdicts": [{"memory_id": HYP, "value": 0.9, "action": "keep", "reason": "good now"}]})
    again = LoopContext(store=store, clock=clock, now_us=clock(), run_id="loop-3", records=RecordStore(store, clock),
                        links=MemoryLinks(store, clock), since_us=window_start, host=_host(host))
    assert run_mem_agent(again)["reviewed"] == 1  # reviewed again because its amendment is new in this window


def test_retire_and_merge_verdicts_become_proposals(store: Store, clock) -> None:
    records = RecordStore(store, clock)
    records.save(Finding.model_validate(f.finding() | {"status": "identified"}))
    records.save(Finding.model_validate(f.finding() | {"finding_id": "find-2", "signature": "d" * 64,
                                                       "status": "identified", "title": "Another finding"}))
    run_fast(_ctx(store, clock, None))
    other = hypothesis_id("find-2")
    judge = {"verdicts": [
        {"memory_id": HYP, "value": 0.1, "action": "retire", "reason": "no longer true"},
        {"memory_id": other, "value": 0.2, "action": "merge", "merge_with": HYP, "reason": "same thing"},
    ]}
    counts = run_mem_agent(_ctx(store, clock, _host(Host(judge=judge))))
    assert counts["proposed"] == 2
    assert RecordStore(store).latest(ImprovementProposal, proposal_id("memory_retirement", HYP, 1)) is not None
    assert RecordStore(store).latest(ImprovementProposal, proposal_id("memory_restructure", other, 1)) is not None
    assert RecordStore(store).latest(SupervisorMemoryRecord, HYP).effective_lifecycle is MemoryLifecycle.OPEN


def test_the_phase_epoch_runs_the_mem_agent_when_a_host_is_given(store: Store, clock) -> None:
    RecordStore(store, clock).save(Finding.model_validate(f.finding() | {"status": "identified"}))
    host = Host(judge=_amend(), edit=EDIT)
    report = maintain(store, clock=clock, milestone=True, host=_host(host))
    phase = {r.loop.value: r for r in report.runs}["phase"]
    assert phase.status == "completed" and phase.counts["amended"] == 1
    assert host.calls == [JUDGE_PROFILE, EDIT_PROFILE]
    report = maintain(store, clock=clock)  # fast only; the mem_agent waits for the next phase epoch
    assert host.calls == [JUDGE_PROFILE, EDIT_PROFILE]
