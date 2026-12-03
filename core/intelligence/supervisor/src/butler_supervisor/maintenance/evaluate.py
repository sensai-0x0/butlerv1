"""Deterministic eval of the memory loops: replay a scenario on a throwaway store and compare what happened.

A case is one JSON line: {"id", "category", "steps": [...], "expect": {...}}.
Steps:   {"finding": {"id", "status", "title"?, "signature"?, "reflections"?}} · {"reflection": {"id"}}
         {"maintain": {"milestone"?, "host"?: {"judge": [verdict...], "edit": {...}}}}
         {"advance_days": n} · {"approve": {"type", "finding"}}
         A scripted host stands in for Butler.app's model calls (mem_agent); memory ids are refs.
Expect:  {"lifecycle": {finding id | "sem:<finding id>": state}} · {"proposals": ["<type>:<finding id>", ...]}
         {"proposal_history": {"<type>:<finding id>": [status, ...]}}
         {"loops": {"fast": completed runs, ...}} · {"links": [[relation, ref, ref], ...]}
         {"search": {"query", "refs": [...]}} · {"amendments": {ref: [status, ...]}}
         {"effective_summary": {ref: text}}
Refs: "hyp:<f>" (the finding's hypothesis), "sem:<f>" (its promoted copy), "find:<f>", "refl:<r>".
"""

from __future__ import annotations

import base64
import hashlib
import json
import os
import sys
import tempfile
from collections.abc import Callable
from pathlib import Path
from typing import Any

from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
from sqlalchemy import select

from butler_supervisor.application.governance import Governance
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.domain.governance import ApprovalDecision, signing_key_id
from butler_supervisor.domain.links import LinkRelation, NodeType
from butler_supervisor.domain.loops import DAY_US
from butler_supervisor.domain.memory import SupervisorMemoryRecord
from butler_supervisor.domain.proposals import ImprovementProposal
from butler_supervisor.domain.reflections import Finding, Reflection
from butler_supervisor.maintenance.apply import apply_approved, promoted_id
from butler_supervisor.maintenance.fast import hypothesis_id
from butler_supervisor.maintenance.maintain import MemAgentHost, maintain
from butler_supervisor.maintenance.mem_agent import JUDGE_PROFILE
from butler_supervisor.storage.amendments import Amendments
from butler_supervisor.storage.clock import from_us
from butler_supervisor.storage.database import Store, open_store
from butler_supervisor.storage.memory_links import MemoryLinks
from butler_supervisor.storage.memory_search import search
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES

START_US = 1_796_000_000_000_000
STEPS = frozenset({"finding", "reflection", "maintain", "advance_days", "approve"})
EXPECTATIONS = frozenset({"lifecycle", "proposals", "proposal_history", "loops", "links", "search", "amendments",
                          "effective_summary"})
CATEGORIES = frozenset({"periodicity", "lifecycle", "governance", "consolidation"})
TITLE = "Procedural questions miss procedural memory"


class EvalError(ValueError):
    pass


class _Clock:
    def __init__(self) -> None:
        self.now = START_US

    def __call__(self) -> int:
        self.now += 1_000
        return self.now


def _validate(case: Any, line_no: int) -> dict[str, Any]:
    if not isinstance(case, dict) or not isinstance(case.get("id"), str) or case.get("category") not in CATEGORIES:
        raise EvalError(f"line {line_no}: needs a string id and a category in {sorted(CATEGORIES)}")
    steps, expect = case.get("steps"), case.get("expect")
    if not isinstance(steps, list) or not isinstance(expect, dict):
        raise EvalError(f"line {line_no}: steps must be a list and expect an object")
    for step in steps:
        if not isinstance(step, dict) or len(step) != 1 or next(iter(step)) not in STEPS:
            raise EvalError(f"line {line_no}: unknown step {step!r}")
    if unknown := set(expect) - EXPECTATIONS:
        raise EvalError(f"line {line_no}: unknown expectation {sorted(unknown)}")
    return case


def load_cases(path: Path) -> list[dict[str, Any]]:
    cases = []
    for line_no, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
        if line.strip() and not line.lstrip().startswith("//"):
            try:
                cases.append(_validate(json.loads(line), line_no))
            except json.JSONDecodeError as error:
                raise EvalError(f"line {line_no}: invalid JSON ({error.msg})") from error
    return cases


def _evidence(source: str, now: int) -> dict[str, Any]:
    return {"evidence_id": f"ev-{source}", "source_type": "event", "source_id": f"evt-{source}",
            "observed_at": from_us(now).isoformat(), "sensitivity": "internal"}


def _finding(spec: dict[str, Any], workspace: str, now: int) -> Finding:
    fid = spec["id"]
    return Finding.model_validate({
        "finding_id": fid, "workspace_id": workspace, "category": "retrieval", "title": spec.get("title", TITLE),
        "description": f"Scenario finding {fid}.", "signature": spec.get("signature", hashlib.sha256(fid.encode())
                                                                            .hexdigest()),
        "epistemic_status": "inferred", "confidence": 0.7, "confidence_rationale": "Scenario.",
        "evidence": [_evidence(fid, now)], "supporting_reflections": spec.get("reflections", []),
        "affected_components": ["retrieval_plan"], "inspected_versions": {"bundle": "a" * 12},
        "first_observed_at": from_us(now).isoformat(), "last_observed_at": from_us(now).isoformat(),
        "status": spec["status"]})


def _reflection(spec: dict[str, Any], workspace: str, now: int) -> Reflection:
    rid = spec["id"]
    return Reflection.model_validate({
        "reflection_id": rid, "scope": "session", "scope_id": f"s-{rid}", "workspace_id": workspace,
        "created_at": from_us(now).isoformat(), "generator_version": "eval-v1", "evidence": [_evidence(rid, now)],
        "status": "accepted"})


def _resolve(ref: str) -> tuple[NodeType, str]:
    kind, _, name = ref.partition(":")
    return {"hyp": (NodeType.MEMORY, hypothesis_id(name)), "sem": (NodeType.MEMORY, promoted_id(hypothesis_id(name))),
            "find": (NodeType.FINDING, name), "refl": (NodeType.REFLECTION, name)}[kind]


class _Scenario:
    def __init__(self, store: Store) -> None:
        self.store = store
        self.clock = _Clock()
        self.records = RecordStore(store, self.clock)
        self.private = Ed25519PrivateKey.generate()
        self.public = self.private.public_key().public_bytes(Encoding.Raw, PublicFormat.Raw)

    def step(self, name: str, spec: Any) -> None:
        actions: dict[str, Callable[[Any], None]] = {
            "finding": lambda s: self.records.save(_finding(s, self.store.workspace_id, self.clock())),
            "reflection": lambda s: self.records.save(_reflection(s, self.store.workspace_id, self.clock())),
            "maintain": self._maintain,
            "advance_days": self._advance,
            "approve": self._approve,
        }
        actions[name](spec)

    def _maintain(self, spec: dict[str, Any]) -> None:
        host = _scripted_host(spec["host"]) if "host" in spec else None
        maintain(self.store, clock=self.clock, milestone=bool(spec.get("milestone")), host=host)

    def _advance(self, days: Any) -> None:
        self.clock.now += int(days) * DAY_US

    def _proposal_for(self, kind: str, finding: str) -> ImprovementProposal | None:
        for link in MemoryLinks(self.store).to_node(NodeType.MEMORY, hypothesis_id(finding)):
            proposal = self.records.latest(ImprovementProposal, link.source_id) if link.source_type is \
                NodeType.PROPOSAL else None
            if proposal is not None and proposal.proposal_type == kind:
                return proposal
        return None

    def _approve(self, spec: dict[str, str]) -> None:
        proposal = self._proposal_for(spec["type"], spec["finding"])
        if proposal is None:
            raise EvalError(f"no {spec['type']} proposal for {spec['finding']}")
        now = self.clock()
        fields = {"approval_id": f"appr-{proposal.proposal_id[-12:]}", "proposal_id": proposal.proposal_id,
                  "proposal_version": proposal.version, "approval_class": "memory.lifecycle",
                  "diff_hash": proposal.proposed_diff_hash, "reviewer_id": "person:local", "reviewer_role": "owner",
                  "decision": "approved", "rationale": "", "decided_at": from_us(now),
                  "expires_at": from_us(now + DAY_US), "authentication_reference": "test_stub",
                  "signing_key_id": signing_key_id(self.public), "signature": "A" * 86 + "==",
                  "workspace_id": self.store.workspace_id}
        payload = ApprovalDecision.model_validate(fields).signing_payload()
        fields["signature"] = base64.b64encode(self.private.sign(payload)).decode()
        # as Butler.app does: record the verified decision (the proposal moves to approved), then apply
        Governance(self.store, SupervisorPolicy(), self.public, self.clock).record_approval(
            ApprovalDecision.model_validate(fields))
        apply_approved(self.store, proposal.proposal_id, self.public, clock=self.clock)

    # --- observations ----------------------------------------------------------------------------------------

    def lifecycle(self, ref: str) -> str | None:
        memory_id = promoted_id(hypothesis_id(ref[4:])) if ref.startswith("sem:") else hypothesis_id(ref)
        record = self.records.latest(SupervisorMemoryRecord, memory_id)
        return None if record is None else record.effective_lifecycle.value

    def proposals(self) -> set[str]:
        table = TABLES["improvement_proposals"]
        found = set()
        with self.store.connect() as connection:
            rows = connection.execute(select(table.c.proposal_id, table.c.proposal_type).distinct()).all()
        by_memory = {hypothesis_id(f): f for f in self._finding_ids()}
        for pid, kind in rows:
            for link in MemoryLinks(self.store).from_node(NodeType.PROPOSAL, pid):
                if link.target_id in by_memory:
                    found.add(f"{kind}:{by_memory[link.target_id]}")
        return found

    def _finding_ids(self) -> list[str]:
        table = TABLES["findings"]
        with self.store.connect() as connection:
            return list(connection.execute(select(table.c.finding_id).distinct()).scalars())

    def completed_runs(self) -> dict[str, int]:
        table = TABLES["loop_runs"]
        with self.store.connect() as connection:
            rows = connection.execute(select(table.c.loop).where(table.c.status == "completed")).scalars()
            counts: dict[str, int] = {}
            for loop in rows:
                counts[loop] = counts.get(loop, 0) + 1
        return counts


def _scripted_host(spec: dict[str, Any]) -> MemAgentHost:
    def resolve(item: dict[str, Any]) -> dict[str, Any]:
        out = dict(item)
        for key in ("memory_id", "merge_with"):
            if isinstance(out.get(key), str) and ":" in out[key]:
                out[key] = _resolve(out[key])[1]
        return out

    judge = spec.get("judge")
    verdicts = {"verdicts": [resolve(v) for v in judge]} if isinstance(judge, list) else judge
    edit = resolve(spec["edit"]) if isinstance(spec.get("edit"), dict) else spec.get("edit")

    def call(method: str, params: dict[str, Any]) -> dict[str, Any]:
        judging = params["profile"] == JUDGE_PROFILE
        return {"output": verdicts if judging else edit, "model": "claude-opus-5-5" if judging else "claude-sonnet-5-5"}

    return MemAgentHost(host_call=call, policy=SupervisorPolicy(), mode="reflect")


def _compare(scenario: _Scenario, expect: dict[str, Any]) -> list[str]:
    problems = []
    for ref, statuses in expect.get("amendments", {}).items():
        got = [a.status.value for a in Amendments(scenario.store).for_memory(_resolve(ref)[1])]
        if got != statuses:
            problems.append(f"{ref} amendments: expected {statuses}, got {got}")
    for ref, summary in expect.get("effective_summary", {}).items():
        record = scenario.records.latest(SupervisorMemoryRecord, _resolve(ref)[1])
        got = None if record is None else Amendments(scenario.store).effective(record).record.summary
        if got != summary:
            problems.append(f"{ref} summary: expected {summary!r}, got {got!r}")
    for ref, state in expect.get("lifecycle", {}).items():
        got = scenario.lifecycle(ref)
        if got != state:
            problems.append(f"{ref}: expected {state}, got {got}")
    if "proposals" in expect and scenario.proposals() != set(expect["proposals"]):
        problems.append(f"proposals: expected {sorted(expect['proposals'])}, got {sorted(scenario.proposals())}")
    for ref, statuses in expect.get("proposal_history", {}).items():
        kind, _, finding = ref.partition(":")
        proposal = scenario._proposal_for(kind, finding)
        got = [] if proposal is None else [p.status for p in scenario.records.history(
            ImprovementProposal, proposal.proposal_id)]
        if got != statuses:
            problems.append(f"{ref} history: expected {statuses}, got {got}")
    runs = scenario.completed_runs()
    problems += [f"{loop} loop: expected {n} completed run(s), got {runs.get(loop, 0)}"
                 for loop, n in expect.get("loops", {}).items() if runs.get(loop, 0) != n]
    links = {(x.relation.value, x.source_type, x.source_id, x.target_type, x.target_id)
             for x in MemoryLinks(scenario.store).all()}
    for relation, source, target in expect.get("links", []):
        wanted = (LinkRelation(relation).value, *_resolve(source), *_resolve(target))
        if wanted not in links:
            problems.append(f"missing link {relation} {source} -> {target}")
    if "search" in expect:
        hits = [h.memory_id for h in search(scenario.store, expect["search"]["query"], clock=scenario.clock)]
        wanted_ids = [_resolve(r)[1] for r in expect["search"]["refs"]]
        if hits != wanted_ids:
            problems.append(f"search: expected {expect['search']['refs']}, got {len(hits)} other hit(s)")
    return problems


def run_case(case: dict[str, Any]) -> list[str]:
    with tempfile.TemporaryDirectory() as scratch:
        directory = Path(scratch) / "store"
        store = open_store(directory, os.urandom(32), "ws-eval")
        try:
            scenario = _Scenario(store)
            for step in case["steps"]:
                name, spec = next(iter(step.items()))
                scenario.step(name, spec)
            return _compare(scenario, case.get("expect", {}))
        finally:
            store.close()


def run_eval(path: Path) -> dict[str, Any]:
    cases = load_cases(path)
    failures = {case["id"]: problems for case in cases if (problems := run_case(case))}
    return {"dataset": path.name, "cases": len(cases), "failed": sorted(failures), "failures": failures,
            "pass_rate": round(1 - len(failures) / len(cases), 4) if cases else 0.0}


def main(argv: list[str] | None = None) -> int:
    args = argv if argv is not None else sys.argv[1:]
    path = Path(args[0]) if args else Path(__file__).resolve().parents[3] / "evals" / "memory_loops.jsonl"
    report = run_eval(path)
    sys.stdout.write(json.dumps(report, indent=2, sort_keys=True) + "\n")
    return 0 if not report["failed"] and report["cases"] else 1


if __name__ == "__main__":
    sys.exit(main())
