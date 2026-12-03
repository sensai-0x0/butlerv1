"""The Supervisor's stdio server: hello → ingest / status / reflect → shutdown (S4, S5).

Butler.app is the only peer. It opens with `supervisor.hello`, which carries the store key, workspace, mode and the
pinned policy hash; the store is opened only then. Ingest is per event: one bad event is dead-lettered, never the
batch. Methods of later phases answer `not_allowed` rather than pretending. stdout carries frames only.

The channel is bidirectional during `supervisor.reflect`: the Supervisor asks Butler.app for one model call
(`host.model.generate`) and, while it waits, keeps answering Butler's other requests (a second reflection is
refused as a conflict). If the stream itself breaks, the server stops and Butler.app restarts it.
"""

from __future__ import annotations

import base64
import hashlib
import json
import logging
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any, BinaryIO

from pydantic import ValidationError
from sqlalchemy import func, select

from butler_supervisor import __version__, diagnostics
from butler_supervisor.api.framing import FrameError, read_frame, write_frame
from butler_supervisor.api.protocol import (
    METHOD_MODELS,
    PROTOCOL_VERSION,
    BundleGetResult,
    ExperimentRunResult,
    GovernanceResult,
    HelloParams,
    HelloResult,
    IngestResult,
    LoopRunResult,
    MaintainResult,
    MemoryApplyResult,
    ProposalShowResult,
    ProposalsListResult,
    ProposalSummary,
    ProtocolError,
    ReflectParams,
    StatusResult,
    SupervisorEnvelope,
)
from butler_supervisor.application.experiments import ExperimentError, ExperimentRunner
from butler_supervisor.application.governance import Governance, GovernanceError
from butler_supervisor.application.improve import Improver
from butler_supervisor.application.monitor import Monitor
from butler_supervisor.application.policy import SupervisorPolicy
from butler_supervisor.application.proposals import TransitionError
from butler_supervisor.application.reflect import HostCallError, Reflector
from butler_supervisor.application.triggers import due_sessions
from butler_supervisor.domain.reflections import Finding
from butler_supervisor.maintenance.apply import MEMORY_CLASS, apply_approved
from butler_supervisor.maintenance.maintain import MemAgentHost, maintain
from butler_supervisor.storage import migrator
from butler_supervisor.storage.clock import Clock, system_clock
from butler_supervisor.storage.database import Store, StoreError, open_store
from butler_supervisor.storage.events import EventStore
from butler_supervisor.storage.records import RecordStore
from butler_supervisor.storage.schema import TABLES

MAX_EVENTS_PER_BATCH = 100
LATER_PHASES: set[str] = set()
# Methods that can make their own host call (model calls, rollback requests); refused while one is outstanding.
CALLS_THE_HOST = frozenset({"supervisor.hello", "supervisor.reflect", "supervisor.maintain"})
OPEN_FINDING_STATUSES = ("identified", "investigating", "substantiated")


class MethodError(Exception):
    def __init__(self, code: str, message: str, retryable: bool = False) -> None:
        super().__init__(message)
        self.payload = ProtocolError(code=code, message=message[:500], retryable=retryable)


@dataclass
class Session:
    store: Store
    mode: str
    approval_key: bytes = b""  # Butler.app's Ed25519 public key: verify approvals, never create them


class SupervisorServer:
    def __init__(self, store_dir: Path, policy_path: Path | None = None, clock: Clock = system_clock) -> None:
        self.store_dir = store_dir
        self.policy_path = policy_path
        self.policy = SupervisorPolicy.load(policy_path)
        self.clock = clock
        self.session: Session | None = None
        self.running = True
        self.reflecting = False
        self.maintaining = False
        self._reader: BinaryIO | None = None
        self._writer: BinaryIO | None = None
        self._host_calls = 0
        self._waiting = 0  # host calls in progress; requests that could make their own are refused meanwhile
        self.handlers: dict[str, Callable[[dict[str, Any]], dict[str, Any]]] = {
            "supervisor.hello": self._hello, "supervisor.ingest": self._ingest,
            "supervisor.status": self._status, "supervisor.reflect": self._reflect,
            "supervisor.proposals.list": self._proposals_list, "supervisor.proposal.show": self._proposal_show,
            "supervisor.experiment.run": self._experiment_run,
            "supervisor.approval.record": self._approval_record,
            "supervisor.deployment.record": self._deployment_record,
            "supervisor.memory.apply": self._memory_apply, "supervisor.bundle.get": self._bundle_get,
            "supervisor.maintain": self._maintain,
            "supervisor.shutdown": self._shutdown,
        }

    # --- loop ------------------------------------------------------------------------------------------------

    def serve(self, reader: BinaryIO, writer: BinaryIO) -> int:
        self._reader, self._writer = reader, writer
        try:
            while self.running:
                body = read_frame(reader)
                if body is None:
                    break
                reply = self.handle(body)
                if reply is not None:
                    write_frame(writer, reply)
        except FrameError:
            return 2
        finally:
            self.close()
        return 0

    def handle(self, body: bytes) -> bytes | None:
        envelope = self._parse(body)
        if not isinstance(envelope, SupervisorEnvelope):
            return envelope
        if envelope.method is None:
            return None  # a late reply to a host call that already gave up
        return self._dispatch(envelope)

    def _parse(self, body: bytes) -> SupervisorEnvelope | bytes | None:
        try:
            raw = json.loads(body)
        except json.JSONDecodeError:
            return None  # not JSON: nothing to address a reply to
        try:
            return SupervisorEnvelope.model_validate(raw)
        except ValidationError:
            request_id = raw.get("id") if isinstance(raw, dict) else None
            if not isinstance(request_id, str) or not 0 < len(request_id) <= 128:
                return None
            return self._reply(request_id, error=ProtocolError(code="invalid_request", message="malformed frame"))

    def _dispatch(self, envelope: SupervisorEnvelope) -> bytes:
        assert envelope.method is not None
        try:
            handler = self.handlers.get(envelope.method)
            if handler is None:
                code = "not_allowed" if envelope.method in LATER_PHASES else "invalid_request"
                raise MethodError(code, f"{envelope.method} is not available in this build")
            if self._waiting and envelope.method in CALLS_THE_HOST:
                # One host call at a time: a nested one would wait on a reply the outer call might consume.
                raise MethodError("conflict", "waiting on Butler.app; try again shortly", retryable=True)
            result = handler(envelope.params or {})
        except MethodError as error:
            return self._reply(envelope.id, error=error.payload)
        except StoreError as error:
            return self._reply(envelope.id, error=ProtocolError(code="store_error", message=str(error)[:500]))
        except FrameError:
            raise  # the stream itself broke: stop, Butler.app restarts the process
        except Exception as error:
            # Shape only on stderr: the method and the exception type, never its message (it may carry content).
            diagnostics.log("request_failed", level=logging.ERROR, method=envelope.method,
                            error_class=type(error).__name__)
            return self._reply(envelope.id, error=ProtocolError(
                code="internal", message="the Supervisor hit an unexpected error; it is safe to try again",
                retryable=True))
        return self._reply(envelope.id, result=result)

    def _reply(self, in_reply_to: str, result: dict[str, Any] | None = None,
               error: ProtocolError | None = None) -> bytes:
        envelope = SupervisorEnvelope(protocol_version=PROTOCOL_VERSION, id=f"s-{in_reply_to}"[:128],
                                      in_reply_to=in_reply_to, result=result, error=error)
        return envelope.model_dump_json(exclude_none=True).encode()

    def close(self) -> None:
        if self.session is not None:
            self.session.store.close()
            self.session = None

    # --- calls to Butler.app ---------------------------------------------------------------------------------

    def host_call(self, method: str, params: dict[str, Any]) -> dict[str, Any]:
        """One request to Butler.app; answers Butler's own requests while waiting. Raises HostCallError."""
        if self._reader is None or self._writer is None:
            raise HostCallError("no host connection")
        params_model, result_model = METHOD_MODELS[method]
        assert params_model is not None
        checked = params_model.model_validate(params).model_dump(mode="json", exclude_none=True)
        self._host_calls += 1
        call_id = f"h-{self._host_calls}"
        request = SupervisorEnvelope(protocol_version=PROTOCOL_VERSION, id=call_id, method=method, params=checked)
        write_frame(self._writer, request.model_dump_json(exclude_none=True).encode())
        self._waiting += 1
        try:
            return self._await_reply(call_id, result_model)
        finally:
            self._waiting -= 1

    def _await_reply(self, call_id: str, result_model: Any) -> dict[str, Any]:
        assert self._reader is not None and self._writer is not None
        while True:
            body = read_frame(self._reader)
            if body is None:
                self.running = False
                raise HostCallError("Butler.app closed the connection")
            envelope = self._parse(body)
            if not isinstance(envelope, SupervisorEnvelope):
                if envelope is not None:
                    write_frame(self._writer, envelope)
                continue
            if envelope.method is None:
                if envelope.in_reply_to != call_id:
                    continue
                if envelope.error is not None or envelope.result is None:
                    raise HostCallError(envelope.error.code if envelope.error else "empty result")
                try:
                    return result_model.model_validate(envelope.result).model_dump(mode="json")
                except ValidationError as error:
                    raise HostCallError("invalid host result") from error
            write_frame(self._writer, self._dispatch(envelope))
            if not self.running:
                raise HostCallError("shutting down")

    # --- methods ---------------------------------------------------------------------------------------------

    def _require(self) -> Session:
        if self.session is None:
            raise MethodError("invalid_request", "supervisor.hello first")
        return self.session

    def _hello(self, params: dict[str, Any]) -> dict[str, Any]:
        if self.reflecting or self.maintaining:
            raise MethodError("conflict", "a reflection or prune is running", retryable=True)
        try:
            hello = HelloParams.model_validate(params)
        except ValidationError as error:
            raise MethodError("invalid_request", f"bad hello: {error.error_count()} problems") from error
        if self.policy_path is not None:
            actual = hashlib.sha256(self.policy_path.read_bytes()).hexdigest()
            if actual != hello.policy_sha256:
                raise MethodError("not_allowed", "the policy does not match the hash Butler pinned")
        self.close()
        store = open_store(self.store_dir, base64.b64decode(hello.store_key_b64), hello.workspace_id)
        self.session = Session(store, hello.mode, base64.b64decode(hello.approval_public_key_b64))
        result = HelloResult(protocol_version=PROTOCOL_VERSION, supervisor_version=__version__,
                             store_revision=migrator.current(store.engine) or "none")
        return result.model_dump(mode="json")

    def _ingest(self, params: dict[str, Any]) -> dict[str, Any]:
        session = self._require()
        events = params.get("events")
        if not isinstance(events, list) or not 1 <= len(events) <= MAX_EVENTS_PER_BATCH:
            raise MethodError("invalid_request", f"events must be a list of 1..{MAX_EVENTS_PER_BATCH}")
        outcome = EventStore(session.store, self.clock).ingest(events)
        due = due_sessions(session.store, events, self.policy, session.mode, self.clock) if outcome.accepted else ()
        if outcome.accepted:
            # Inside another host call the rollback request waits for the next ingest (the monitor retries it).
            host = None if self._waiting else self.host_call
            Monitor(session.store, self.policy, session.mode, host, self.clock).check()
        return IngestResult(accepted=outcome.accepted, duplicates=outcome.duplicates,
                            dead_lettered=outcome.dead_lettered, reflect_due=due).model_dump(mode="json")

    def _reflect(self, params: dict[str, Any]) -> dict[str, Any]:
        session = self._require()
        try:
            request = ReflectParams.model_validate(params)
        except ValidationError as error:
            raise MethodError("invalid_request", "bad reflect params") from error
        if self.reflecting or self.maintaining:
            raise MethodError("conflict", "a reflection or prune is already running", retryable=True)
        self.reflecting = True
        try:
            reflector = Reflector(session.store, self.policy, session.mode, self.host_call, self.clock)
            return reflector.reflect(request.scope_id).result.model_dump(mode="json", exclude_none=True)
        finally:
            self.reflecting = False

    def _params(self, method: str, params: dict[str, Any]) -> Any:
        model = METHOD_MODELS[method][0]
        assert model is not None
        try:
            return model.model_validate(params)
        except ValidationError as error:
            raise MethodError("invalid_request", f"bad {method} params") from error

    def _proposals_list(self, params: dict[str, Any]) -> dict[str, Any]:
        session = self._require()
        request = self._params("supervisor.proposals.list", params)
        improver = Improver(session.store, self.policy, session.mode, self.clock)
        summaries = [ProposalSummary(proposal_id=p.proposal_id, version=p.version, title=p.title,
                                     approval_class=p.approval_class, status=p.status)
                     for p in improver.proposals.all_latest(request.status)]
        return ProposalsListResult(proposals=tuple(summaries)).model_dump(mode="json")

    def _proposal_show(self, params: dict[str, Any]) -> dict[str, Any]:
        session = self._require()
        request = self._params("supervisor.proposal.show", params)
        improver = Improver(session.store, self.policy, session.mode, self.clock)
        proposal = improver.proposals.latest(request.proposal_id)
        if proposal is None:
            raise MethodError("not_found", "no such proposal")
        records = RecordStore(session.store, self.clock)
        findings = tuple(f for i in proposal.supporting_findings if (f := records.latest(Finding, i)) is not None)
        runner = ExperimentRunner(session.store, records, clock=self.clock)
        return ProposalShowResult(proposal=proposal, findings=findings,
                                  experiments=runner.history(proposal.proposal_id)).model_dump(mode="json")

    def _experiment_run(self, params: dict[str, Any]) -> dict[str, Any]:
        session = self._require()
        request = self._params("supervisor.experiment.run", params)
        improver = Improver(session.store, self.policy, session.mode, self.clock)
        try:
            run = improver.evaluate(request.proposal_id)
        except PermissionError as error:
            raise MethodError("not_allowed", str(error)) from error
        except LookupError as error:
            raise MethodError("not_found", "no such proposal") from error
        except ExperimentError as error:
            raise MethodError("conflict", str(error)) from error
        return ExperimentRunResult(experiment=run).model_dump(mode="json")

    def _governance(self) -> Governance:
        session = self._require()
        return Governance(session.store, self.policy, session.approval_key, self.clock)

    def _approval_record(self, params: dict[str, Any]) -> dict[str, Any]:
        request = self._params("supervisor.approval.record", params)
        try:
            proposal = self._governance().record_approval(request.approval)
        except LookupError as error:
            raise MethodError("not_found", "no such proposal") from error
        except (GovernanceError, TransitionError) as error:
            raise MethodError("not_allowed", str(error)) from error
        return GovernanceResult(proposal_id=proposal.proposal_id, status=proposal.status).model_dump(mode="json")

    def _deployment_record(self, params: dict[str, Any]) -> dict[str, Any]:
        request = self._params("supervisor.deployment.record", params)
        try:
            proposal = self._governance().record_deployment(request.deployment)
        except LookupError as error:
            raise MethodError("not_found", "a bundle the deployment names is unknown") from error
        except (GovernanceError, TransitionError) as error:
            raise MethodError("not_allowed", str(error)) from error
        result = GovernanceResult(proposal_id=proposal.proposal_id if proposal else None,
                                  status=proposal.status if proposal else None)
        return result.model_dump(mode="json")

    def _memory_apply(self, params: dict[str, Any]) -> dict[str, Any]:
        session = self._require()
        request = self._params("supervisor.memory.apply", params)
        with session.store.unit_of_work():  # applying the change and accepting the proposal commit together
            outcome = apply_approved(session.store, request.proposal_id, session.approval_key, clock=self.clock,
                                     ttl_hours=self.policy.approval_ttl_hours(MEMORY_CLASS))
            if outcome.applied:
                governance = self._governance()
                proposal = governance.proposals.latest(request.proposal_id)
                if proposal is not None and proposal.status == "approved":
                    governance.proposals.save(
                        governance.proposals_transition(proposal, "accepted", actor="supervisor"))
        return MemoryApplyResult(proposal_id=outcome.proposal_id, applied=outcome.applied,
                                 reason=outcome.reason[:200] or "none").model_dump(mode="json")

    def _maintain(self, params: dict[str, Any]) -> dict[str, Any]:
        """A prune: retention, then the due loops; in the phase epoch the mem_agent calls models via the host."""
        session = self._require()
        request = self._params("supervisor.maintain", params)
        if not self.policy.allows(session.mode, "write_supervisor_memory"):
            raise MethodError("not_allowed", f"mode {session.mode} does not allow maintaining supervisor memory")
        if self.maintaining or self.reflecting:
            raise MethodError("conflict", "a prune or reflection is already running", retryable=True)
        self.maintaining = True
        try:
            host = MemAgentHost(host_call=self.host_call, policy=self.policy, mode=session.mode)
            report = maintain(session.store, clock=self.clock, milestone=request.milestone, host=host)
        finally:
            self.maintaining = False
        loops = tuple(LoopRunResult(loop=r.loop.value, status=r.status, reason=r.reason[:200] or "none",
                                    counts=dict(r.counts), next_due_us=r.next_due_us) for r in report.runs)
        return MaintainResult(purged_events=report.purged_events, purged_dead_letters=report.purged_dead_letters,
                              loops=loops).model_dump(mode="json")

    def _bundle_get(self, params: dict[str, Any]) -> dict[str, Any]:
        request = self._params("supervisor.bundle.get", params)
        try:
            raw = self._governance().bundle_bytes(request.bundle_version)
        except LookupError as error:
            raise MethodError("not_found", "no such bundle") from error
        return BundleGetResult(bundle_version=request.bundle_version,
                               canonical_b64=base64.b64encode(raw).decode()).model_dump(mode="json")

    def _status(self, params: dict[str, Any]) -> dict[str, Any]:
        session = self._require()
        if params:
            raise MethodError("invalid_request", "supervisor.status takes no params")
        events, findings = TABLES["supervisor_events"], TABLES["findings"]
        latest = select(findings.c.finding_id, func.max(findings.c.revision).label("rev")).group_by(
            findings.c.finding_id).subquery()
        with session.store.connect() as connection:
            count = connection.execute(select(func.count()).select_from(events)).scalar_one()
            dead = connection.execute(select(func.count()).select_from(TABLES["dead_letters"])).scalar_one()
            lag = connection.execute(select(func.max(events.c.ingested_at_us - events.c.recorded_at_us))).scalar()
            open_findings = connection.execute(select(func.count()).select_from(findings.join(
                latest, (findings.c.finding_id == latest.c.finding_id) & (findings.c.revision == latest.c.rev)))
                .where(findings.c.status.in_(OPEN_FINDING_STATUSES))).scalar_one()
        calls = Reflector(session.store, self.policy, session.mode, None, self.clock).calls_today()
        return StatusResult(mode=session.mode, store_ok=True, events=count, open_findings=open_findings,
                            open_proposals=0, supervise_calls_today=calls, dead_letters=dead,
                            max_ingest_lag_ms=max(0, (lag or 0) // 1000)).model_dump(mode="json")

    def _shutdown(self, params: dict[str, Any]) -> dict[str, Any]:
        self.running = False
        return {"ok": True}
