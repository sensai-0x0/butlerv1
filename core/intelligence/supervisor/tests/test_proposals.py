"""S6: bundle parity with the runtime, candidates, the proposal state machine, drafting, replay experiments,
protected datasets, and the proposal methods on the server."""

from __future__ import annotations

import base64
import io
import json
import os
import struct
from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import Any

import pytest
from butler_runtime.runtime.behaviour import bundle_version as runtime_version
from butler_runtime.runtime.behaviour import canonical_bytes, default_bundle, from_document

from butler_supervisor.api.framing import read_frame
from butler_supervisor.api.server import SupervisorServer
from butler_supervisor.application.bundles import CandidateError, apply_changes, baseline
from butler_supervisor.application.detectors import DETECTORS
from butler_supervisor.application.experiments import ExperimentError
from butler_supervisor.application.findings import finding_id
from butler_supervisor.application.improve import Improver
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.proposals import TransitionError, transition
from butler_supervisor.domain.primitives import EpistemicStatus, EvidenceRef, sha256_hex
from butler_supervisor.domain.proposals import ChangeOp, ImprovementProposal
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.evaluation import datasets
from butler_supervisor.storage.database import Store
from butler_supervisor.storage.records import RecordStore

NOW = datetime(2026, 12, 3, 4, 0, tzinfo=UTC)
POLICY = SupervisorPolicy()


def make_finding(name: str, status: str = "substantiated") -> Finding:
    d = next(d for d in DETECTORS if d.name == name)
    signature = sha256_hex({"category": d.category, "component": d.component, "pattern": d.name})
    evidence = EvidenceRef(evidence_id=f"ck-{name}", source_type="deterministic_check", source_id=f"check.{name}",
                           observed_at=NOW)
    return Finding(finding_id=finding_id(signature), workspace_id="ws-local", category=d.category,
                   title=f"{name} in {d.component}", description=d.description, signature=signature,
                   epistemic_status=EpistemicStatus.OBSERVED, confidence=0.7, confidence_rationale="counted",
                   evidence=(evidence,), supporting_reflections=("rfl-1", "rfl-2"), affected_components=(d.component,),
                   inspected_versions={}, first_observed_at=NOW, last_observed_at=NOW, status=status)


def saved(store: Store, *names: str) -> list[Finding]:
    records = RecordStore(store)
    out = [make_finding(n) for n in names]
    for f in out:
        records.save(f)
    return out


# --- bundles -------------------------------------------------------------------------------------------------

def test_supervisor_and_runtime_agree_on_bundle_bytes_and_versions() -> None:
    base = baseline()
    assert base.canonical_bytes() == canonical_bytes(default_bundle())
    assert base.version() == runtime_version(default_bundle())
    candidate = apply_changes(base, (ChangeOp(op="replace", path="/retrieval_plan/per_tier_quota", value=2),))
    document = candidate.model_dump(mode="json", exclude_none=True)
    assert from_document(document).version == candidate.version() and candidate.parent_version == base.version()


def test_candidates_must_change_something_runnable() -> None:
    base = baseline()
    for changes in [(ChangeOp(op="replace", path="/nope/x", value=1),),
                    (ChangeOp(op="add", path="/retrieval_plan/per_tier_quota", value=2),),
                    (ChangeOp(op="remove", path="/retrieval_plan/missing"),),
                    (ChangeOp(op="replace", path="/retrieval_plan/missing", value=1),),
                    (ChangeOp(op="replace", path="/retrieval_plan/per_tier_quota", value=99),),
                    (ChangeOp(op="replace", path="/prompt_versions/chat", value="chat-v9"),),  # not shipped
                    (ChangeOp(op="replace", path="/retrieval_plan/per_tier_quota", value=3),),  # no change
                    (ChangeOp(op="remove", path="/supervision_defaults"),)]:  # a required part of the contract
        with pytest.raises(CandidateError):
            apply_changes(base, changes)


# --- state machine and drafting --------------------------------------------------------------------------------

def test_drafting_and_the_state_machine(store: Store) -> None:
    improver = Improver(store, POLICY, "reflect")
    findings = saved(store, "sources_not_cited", "call_failures")
    drafted = improver.after_reflection([*findings, make_finding("answers_stopped", status="identified")])
    by_type = {p.approval_class: p for p in drafted}
    assert set(by_type) == {"bundle.low", "repo"} and all(p.status == "proposed" for p in drafted)
    bundle, repo = by_type["bundle.low"], by_type["repo"]
    assert bundle.candidate_bundle_version and bundle.baseline_versions["bundle"] == baseline().version()
    assert repo.candidate_bundle_version is None and repo.proposed_changes[0].path.startswith("/repo/")
    assert improver.after_reflection(findings) == ()  # already proposed
    assert Improver(store, POLICY, "observe").after_reflection(findings) == ()  # observe never proposes

    # Transition times follow the proposals' own (real-clock) creation, never a fixed instant.
    LATER = max(bundle.created_at, repo.created_at) + timedelta(minutes=1)
    with pytest.raises(TransitionError, match="not a legal"):
        transition(bundle, "promoted", LATER)
    with pytest.raises(TransitionError, match="only bundle"):
        transition(repo, "awaiting_evaluation", LATER)
    waiting = transition(transition(transition(bundle, "awaiting_evaluation", LATER), "evaluating", LATER),
                         "awaiting_approval", LATER)
    for person_only in ("approved", "rejected"):
        with pytest.raises(TransitionError, match="only a person"):
            transition(waiting, person_only, LATER)
    assert transition(waiting, "approved", LATER, actor="person").status == "approved"

    # memory.lifecycle is deterministic (AUTHORITY.md): it goes to a person without an experiment; others cannot.
    memory = ImprovementProposal.model_validate(repo.model_dump() | {"approval_class": "memory.lifecycle",
                                                                    "proposal_type": "memory_retirement"})
    assert transition(memory, "awaiting_approval", LATER).status == "awaiting_approval"
    for skipping in (bundle, repo):
        with pytest.raises(TransitionError, match="need a passing experiment"):
            transition(skipping, "awaiting_approval", LATER)


# --- experiments -----------------------------------------------------------------------------------------------

@pytest.mark.parametrize(("pattern", "result", "status"), [
    ("sources_not_cited", "passed", "awaiting_approval"),
    ("empty_memory", "passed", "awaiting_approval"),
    ("answers_retried", "passed", "awaiting_approval"),  # costs more: a declared, visible trade-off
    ("procedural_unused", "failed", "blocked"),  # a bad idea is stopped before a person sees it
])
def test_experiments_decide_what_reaches_a_person(store: Store, pattern: str, result: str, status: str) -> None:
    improver = Improver(store, POLICY, "experiment")
    (proposal,) = improver.after_reflection(saved(store, pattern))
    runs = improver._runner.history(proposal.proposal_id)
    assert len(runs) == 1 and runs[0].result == result
    assert improver.proposals.latest(proposal.proposal_id).status == status
    run = runs[0]
    manifest = run.reproducibility_manifest
    assert manifest.provider == "fake" and manifest.candidate_bundle_version == proposal.candidate_bundle_version
    assert manifest.dataset_version == datasets.actual()["replay_v1.jsonl"]
    if result == "failed":
        assert run.regressions and run.failure_examples
    if pattern == "answers_retried":
        assert run.candidate_metrics["cost.relative_per_turn"] > run.baseline_metrics["cost.relative_per_turn"]
        assert not run.regressions


def test_evaluation_gates(store: Store) -> None:
    (proposal,) = Improver(store, POLICY, "reflect").after_reflection(saved(store, "sources_not_cited"))
    with pytest.raises(PermissionError):
        Improver(store, POLICY, "reflect").evaluate(proposal.proposal_id)
    experimenting = Improver(store, POLICY, "experiment")
    with pytest.raises(LookupError):
        experimenting.evaluate("prp-missing")
    assert experimenting.evaluate(proposal.proposal_id).result == "passed"
    with pytest.raises(ExperimentError, match="cannot be evaluated"):
        experimenting.evaluate(proposal.proposal_id)  # already awaiting approval


def test_protected_datasets(monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture) -> None:
    assert datasets.problems() == [] and datasets.main(["--check"]) == 0
    tampered = dict(datasets.actual()) | {"replay_v1.jsonl": "0" * 64}
    monkeypatch.setattr(datasets, "actual", lambda: tampered)
    assert datasets.main(["--check"]) == 1
    assert "changed without updating the manifest" in capsys.readouterr().err
    monkeypatch.setattr(datasets, "actual", lambda: {"new.jsonl": "1" * 64})
    assert len(datasets.problems()) == 7  # 3 missing, 1 unlisted, 3 listed but absent


# --- server ----------------------------------------------------------------------------------------------------

def frame(payload: dict[str, Any]) -> bytes:
    body = json.dumps(payload).encode()
    return struct.pack("<I", len(body)) + body


def req(rid: str, method: str, params: dict[str, Any] | None = None) -> dict[str, Any]:
    return {"protocol_version": 1, "id": rid, "method": method, "params": params or {}}


def test_server_lists_shows_and_runs(store_dir: Path, key: bytes) -> None:
    from butler_supervisor.storage.database import open_store

    seeded = open_store(store_dir, key, "ws-local")
    (proposal,) = Improver(seeded, POLICY, "experiment").after_reflection(saved(seeded, "empty_memory"))
    (pending,) = Improver(seeded, POLICY, "reflect").after_reflection(saved(seeded, "sources_not_cited"))
    seeded.close()
    hello = req("h", "supervisor.hello", {"protocol_version": 1, "host_version": "t", "workspace_id": "ws-local",
                                          "mode": "experiment", "policy_sha256": "0" * 64,
                                          "store_key_b64": base64.b64encode(key).decode(),
                                          "approval_public_key_b64": base64.b64encode(os.urandom(32)).decode()})
    inbound = b"".join(frame(f) for f in [
        hello, req("l", "supervisor.proposals.list", {"status": "awaiting_approval"}),
        req("s", "supervisor.proposal.show", {"proposal_id": proposal.proposal_id}),
        req("x", "supervisor.experiment.run", {"proposal_id": pending.proposal_id}),
        req("x2", "supervisor.experiment.run", {"proposal_id": pending.proposal_id}),
        req("m", "supervisor.proposal.show", {"proposal_id": "prp-none"}),
        req("b", "supervisor.proposals.list", {"status": "nonsense"})])
    writer = io.BytesIO()
    SupervisorServer(store_dir).serve(io.BytesIO(inbound), writer)
    writer.seek(0)
    by = {fr["in_reply_to"]: fr for fr in (json.loads(b) for b in iter(lambda: read_frame(writer), None))}
    assert [p["proposal_id"] for p in by["l"]["result"]["proposals"]] == [proposal.proposal_id]
    shown = by["s"]["result"]
    assert shown["proposal"]["status"] == "awaiting_approval" and len(shown["findings"]) == 1
    assert shown["experiments"][0]["result"] == "passed"
    assert by["x"]["result"]["experiment"]["result"] == "passed"
    assert by["x2"]["error"]["code"] == "conflict"
    assert by["m"]["error"]["code"] == "not_found" and by["b"]["error"]["code"] == "invalid_request"
