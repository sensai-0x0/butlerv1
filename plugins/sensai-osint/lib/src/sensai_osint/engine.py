"""The engine: the one enforcement point for every investigation step, whoever asks (Claude Code or Butler).

run_step: case open? → ethics policy (allow / pause / deny) → tool installed? → sandboxed run (or HTTPS fetch) →
parse into findings and links → output screening (drop hard-limit data, quarantine grey data) → persist with
provenance. pivot: keep choosing the next useful (tool, entity) pair from the growing graph until the budget,
the depth limit or the candidates run out, so each finding feeds the next step.
"""

from __future__ import annotations

import shutil
import subprocess
import time
import uuid
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path

import httpx

from sensai_osint.adapters import AnyAdapter, default_registry, is_http
from sensai_osint.authn import Approver, Secrets
from sensai_osint.cases import Case, CaseSpec, CaseStatus
from sensai_osint.models import PERSON_TYPES, EntityRef, Finding, ParseResult, now
from sensai_osint.policy import Verdict, evaluate, screen
from sensai_osint.sandbox import Runner, private_workdir
from sensai_osint.skills import tools_for
from sensai_osint.store.repo import Store, StoredEntity

MAX_DOWNLOAD_BYTES = 25 * 1024 * 1024


@dataclass(frozen=True)
class StepOutcome:
    tool: str
    entity: str
    outcome: str  # ran | paused | denied | missing_tool | failed
    detail: str = ""
    new_entities: int = 0
    pause_id: str | None = None

    def as_dict(self) -> dict[str, object]:
        return {k: v for k, v in self.__dict__.items() if v not in (None, "", 0) or k == "outcome"}


class Engine:
    def __init__(self, store: Store, runner: Runner, approver: Approver, secrets: Secrets,
                 registry: dict[str, AnyAdapter] | None = None,
                 workdir: Callable[[], Path] = private_workdir, which: Callable[[str], str | None] = shutil.which):
        self.store = store
        self.runner = runner
        self.approver = approver
        self.secrets = secrets
        self.registry = registry or default_registry()
        self.workdir = workdir
        self.which = which

    # --- cases -----------------------------------------------------------------------------------------------

    def open_case(self, spec: CaseSpec) -> Case:
        """Person cases need the person's confirmation (Touch ID) at the moment they are opened."""
        authentication = "not_required:non_person_case"
        if spec.is_person_case:
            confirmed = self.approver.confirm(f"Open a {spec.subject_kind.value.replace('_', ' ')} investigation")
            if confirmed is None:
                raise PermissionError("the person did not confirm opening this case")
            authentication = confirmed
        case = Case(case_id=f"case-{uuid.uuid4().hex[:12]}", spec=spec, opened_at=now(), authentication=authentication)
        self.store.create_case(case)
        self.store.commit()
        return case

    def delete_case(self, case_id: str) -> None:
        confirmed = self.approver.confirm("Delete an investigation and all of its data")
        if confirmed is None:
            raise PermissionError("the person did not confirm deleting this case")
        self.store.delete_case(case_id, confirmed)
        self.store.commit()

    def _open_case(self, case_id: str) -> Case:
        case = self.store.case(case_id)
        if case.status is not CaseStatus.OPEN:
            raise PermissionError(f"case {case_id} is closed")
        return case

    # --- one step --------------------------------------------------------------------------------------------

    def run_step(self, case_id: str, tool: str, entity: StoredEntity) -> StepOutcome:
        case = self._open_case(case_id)
        adapter = self.registry[tool]
        spec = adapter.spec
        label = entity.key if entity.ref.type in PERSON_TYPES else entity.ref.value  # never echo person values
        if entity.ref.type not in spec.consumes:
            return StepOutcome(tool, label, "denied", f"{tool} does not take {entity.ref.type.value}")
        if self.store.run_count(case_id) >= case.spec.step_budget:
            return StepOutcome(tool, label, "denied", "the case's step budget is used up")
        approved = self.store.approved_triggers(case_id, tool, entity.key)
        decision = evaluate(case.spec, spec.profile, entity.ref, approved)
        if decision.verdict is Verdict.DENY:
            self.store.record_run(case_id, tool, entity.key, activity=spec.activity.value, outcome="denied",
                                  note="; ".join(decision.reasons)[:500])
            self.store.audit("engine", "step.denied", case_id, f"{tool}: {', '.join(decision.triggers)}")
            self.store.commit()
            return StepOutcome(tool, label, "denied", "; ".join(decision.reasons))
        if decision.verdict is Verdict.PAUSE:
            pause_id = self.store.pending_pause(case_id, tool, entity.key) or self.store.add_pause(
                case_id, tool, entity.key, decision.triggers, decision.reasons)
            self.store.audit("engine", "step.paused", case_id, f"{tool}: {', '.join(decision.triggers)}")
            self.store.commit()
            return StepOutcome(tool, label, "paused", "; ".join(decision.reasons), pause_id=pause_id)
        if not is_http(adapter) and self.which(spec.binary or "") is None:
            self.store.record_run(case_id, tool, entity.key, activity=spec.activity.value, outcome="missing_tool",
                                  note="not installed")
            self.store.commit()
            return StepOutcome(tool, label, "missing_tool", f"install with: sensai-osint tools install {tool}")
        return self._execute(case, adapter, entity, label)

    def _execute(self, case: Case, adapter: AnyAdapter, entity: StoredEntity, label: str) -> StepOutcome:
        spec = adapter.spec
        started = time.monotonic()
        try:
            result, raw, argv = self._invoke(adapter, entity.ref)
        except (OSError, ValueError, PermissionError, httpx.HTTPError, subprocess.SubprocessError) as error:
            self.store.record_run(case.case_id, spec.name, entity.key, activity=spec.activity.value,
                                  outcome="failed", note=f"{type(error).__name__}: {error}"[:500])
            self.store.commit()
            return StepOutcome(spec.name, label, "failed", f"{type(error).__name__}: {error}"[:300])
        duration = int((time.monotonic() - started) * 1000)
        run_id = self.store.record_run(case.case_id, spec.name, entity.key, activity=spec.activity.value,
                                       outcome="ran", duration_ms=duration, argv=argv, raw=raw)
        new = self._persist(case, entity, run_id, result)
        self.store.audit("engine", "step.ran", case.case_id, f"{spec.name}: {new} new entities")
        self.store.commit()
        return StepOutcome(spec.name, label, "ran", f"{len(result.findings)} findings, {len(result.links)} links",
                           new_entities=new)

    def _invoke(self, adapter: AnyAdapter, ref: EntityRef) -> tuple[ParseResult, str, list[str]]:
        spec = adapter.spec
        if is_http(adapter):
            secret = self.secrets.secret(spec.needs_secret) if spec.needs_secret else None
            return adapter.fetch(ref, secret), "", [spec.name, ref.value]
        workdir = self.workdir()
        try:
            invocation = adapter.invocation(ref, workdir)
            for filename, url in invocation.prepare_downloads.items():
                _download(url, workdir / filename)
            run = self.runner.run(invocation.argv, timeout_s=spec.timeout_s, workdir=workdir,
                                  read_files=invocation.read_files)
            if run.timed_out:
                raise subprocess.TimeoutExpired(invocation.argv, spec.timeout_s)
            return adapter.parse(ref, run.stdout, run.files or {}), run.stdout, invocation.argv
        finally:
            shutil.rmtree(workdir, ignore_errors=True)

    def _persist(self, case: Case, origin: StoredEntity, run_id: str, result: ParseResult) -> int:
        screened = screen(case.spec, result.findings)
        withheld = {(f.entity.type, f.entity.value) for f, _ in screened.quarantined}
        dropped_refs = {(f.entity.type, f.entity.value) for f in result.findings} - withheld - {
            (f.entity.type, f.entity.value) for f in screened.kept}
        depth, new = origin.depth + 1, 0

        def ensure(ref: EntityRef) -> str:
            nonlocal new
            if ref == origin.ref:
                return origin.key
            key, created = self.store.upsert_entity(case.case_id, ref, depth)
            new += int(created)
            return key

        for finding in screened.kept:
            self.store.add_observation(case.case_id, ensure(finding.entity), run_id, finding)
        for link in result.links:
            ends = {(link.source.type, link.source.value), (link.target.type, link.target.value)}
            if ends & (withheld | dropped_refs):
                continue  # never let a link smuggle in an entity the screen held back
            self.store.add_edge(case.case_id, ensure(link.source), ensure(link.target), link.relation, run_id,
                                link.confidence)
        for finding, reason in screened.quarantined:
            self.store.quarantine(case.case_id, run_id, finding, reason)
        self.store.finish_run(run_id, len(screened.kept), new, screened.dropped, len(screened.quarantined))
        if screened.dropped:
            self.store.audit("engine", "output.dropped", case.case_id,
                             f"{screened.dropped} findings never stored ({', '.join(screened.drop_reasons)})")
        return new

    # --- compounding ------------------------------------------------------------------------------------------

    def candidates(self, case_id: str, skill: str | None = None) -> list[tuple[str, StoredEntity]]:
        case = self.store.case(case_id)
        allowed = tools_for(skill, case.spec.subject_kind)
        done = self.store.attempted(case_id)
        pairs = [(adapter.spec.priority, entity.depth, adapter.spec.name, entity)
                 for entity in self.store.entities(case_id) if entity.depth < case.spec.max_depth
                 for adapter in self.registry.values()
                 if adapter.spec.name in allowed and entity.ref.type in adapter.spec.consumes
                 and (adapter.spec.name, entity.key) not in done]
        pairs.sort(key=lambda p: (p[1], p[0], p[2], p[3].key))
        return [(name, entity) for _, _, name, entity in pairs]

    def pivot(self, case_id: str, skill: str | None = None, max_steps: int = 20) -> list[StepOutcome]:
        """Run the next useful steps; paused and denied steps don't stop the others."""
        self._open_case(case_id)  # a closed case refuses even when nothing is left to run
        outcomes: list[StepOutcome] = []
        while len(outcomes) < max_steps:
            pending = self.candidates(case_id, skill)
            if not pending:
                break
            tool, entity = pending[0]
            outcome = self.run_step(case_id, tool, entity)
            outcomes.append(outcome)
            if outcome.outcome == "denied" and "budget" in outcome.detail:
                break
        return outcomes

    # --- human decisions -------------------------------------------------------------------------------------

    def decide(self, pause_id: str, allow: bool, reason: str) -> None:
        if len(reason.strip()) < 5:
            raise ValueError("record a short reason for the decision")
        info = self.store.pause(pause_id)
        if info["status"] != "pending":
            raise ValueError(f"{pause_id} is already decided")
        confirmed = self.approver.confirm(f"{'Allow' if allow else 'Refuse'} a paused {info['tool']} step")
        if confirmed is None:
            raise PermissionError("the person did not confirm this decision")
        self.store.decide_pause(pause_id, allow, reason, confirmed)
        self.store.commit()

    def resolve_quarantine(self, quarantine_id: str, keep: bool, reason: str) -> None:
        confirmed = self.approver.confirm(f"{'Keep' if keep else 'Discard'} a held finding") if keep else "not_required"
        if confirmed is None:
            raise PermissionError("the person did not confirm keeping this finding")
        resolved = self.store.resolve_quarantine(quarantine_id, keep)
        if resolved is not None:
            case_id, run_id, finding = resolved
            key, _ = self.store.upsert_entity(case_id, finding.entity, 1)
            self.store.add_observation(case_id, key, run_id, Finding.model_validate(finding.model_dump()))
        self.store.audit("person", "quarantine.kept" if keep else "quarantine.discarded",
                         resolved[0] if resolved else None, f"{quarantine_id}: {reason[:200]} ({confirmed})")
        self.store.commit()


def _download(url: str, destination: Path) -> None:
    if not url.startswith("https://"):
        raise ValueError("downloads are HTTPS only")
    with httpx.stream("GET", url, timeout=60, follow_redirects=True,
                      headers={"User-Agent": "sensai-osint/0.1"}) as response:
        response.raise_for_status()
        size = 0
        with destination.open("wb") as handle:
            for chunk in response.iter_bytes():
                size += len(chunk)
                if size > MAX_DOWNLOAD_BYTES:
                    raise ValueError("document larger than 25 MB")
                handle.write(chunk)
