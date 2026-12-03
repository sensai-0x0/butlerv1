"""The Supervisor's stdio server (S4): hello → ingest / status / health → shutdown.

Butler.app is the only peer. It opens with `supervisor.hello`, which carries the store key, workspace, mode and the
pinned policy hash; the store is opened only then. Ingest is per event: one bad event is dead-lettered, never the
batch. Methods of later phases answer `not_allowed` rather than pretending. Every frame is answered or, if the
stream itself is broken, the server stops (Butler.app restarts it). stdout carries frames only.
"""

from __future__ import annotations

import base64
import hashlib
import json
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path
from typing import Any, BinaryIO

from pydantic import ValidationError
from sqlalchemy import func, select

from butler_supervisor import __version__
from butler_supervisor.api.framing import FrameError, read_frame, write_frame
from butler_supervisor.api.protocol import (
    PROTOCOL_VERSION,
    HelloParams,
    HelloResult,
    IngestResult,
    ProtocolError,
    StatusResult,
    SupervisorEnvelope,
)
from butler_supervisor.storage import migrator
from butler_supervisor.storage.clock import Clock, system_clock
from butler_supervisor.storage.database import Store, StoreError, open_store
from butler_supervisor.storage.events import EventStore
from butler_supervisor.storage.schema import TABLES

MAX_EVENTS_PER_BATCH = 100
LATER_PHASES = {"supervisor.reflect", "supervisor.proposals.list", "supervisor.proposal.show",
                "supervisor.experiment.run", "supervisor.approval.record", "supervisor.deployment.record"}


class MethodError(Exception):
    def __init__(self, code: str, message: str, retryable: bool = False) -> None:
        super().__init__(message)
        self.payload = ProtocolError(code=code, message=message[:500], retryable=retryable)


@dataclass
class Session:
    store: Store
    mode: str


class SupervisorServer:
    def __init__(self, store_dir: Path, policy_path: Path | None = None, clock: Clock = system_clock) -> None:
        self.store_dir = store_dir
        self.policy_path = policy_path
        self.clock = clock
        self.session: Session | None = None
        self.running = True
        self.handlers: dict[str, Callable[[dict[str, Any]], dict[str, Any]]] = {
            "supervisor.hello": self._hello, "supervisor.ingest": self._ingest,
            "supervisor.status": self._status, "supervisor.shutdown": self._shutdown,
        }

    # --- loop ------------------------------------------------------------------------------------------------

    def serve(self, reader: BinaryIO, writer: BinaryIO) -> int:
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
        try:
            raw = json.loads(body)
        except json.JSONDecodeError:
            return None  # not JSON: nothing to address a reply to
        try:
            envelope = SupervisorEnvelope.model_validate(raw)
        except ValidationError:
            request_id = raw.get("id") if isinstance(raw, dict) else None
            if not isinstance(request_id, str) or not 0 < len(request_id) <= 128:
                return None
            return self._reply(request_id, error=ProtocolError(code="invalid_request", message="malformed frame"))
        if envelope.method is None:
            return None  # replies to host calls are not used before S5
        try:
            handler = self.handlers.get(envelope.method)
            if handler is None:
                code = "not_allowed" if envelope.method in LATER_PHASES else "invalid_request"
                raise MethodError(code, f"{envelope.method} is not available in this build")
            result = handler(envelope.params or {})
        except MethodError as error:
            return self._reply(envelope.id, error=error.payload)
        except StoreError as error:
            return self._reply(envelope.id, error=ProtocolError(code="store_error", message=str(error)[:500]))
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

    # --- methods ---------------------------------------------------------------------------------------------

    def _require(self) -> Session:
        if self.session is None:
            raise MethodError("invalid_request", "supervisor.hello first")
        return self.session

    def _hello(self, params: dict[str, Any]) -> dict[str, Any]:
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
        self.session = Session(store, hello.mode)
        result = HelloResult(protocol_version=PROTOCOL_VERSION, supervisor_version=__version__,
                             store_revision=migrator.current(store.engine) or "none")
        return result.model_dump(mode="json")

    def _ingest(self, params: dict[str, Any]) -> dict[str, Any]:
        session = self._require()
        events = params.get("events")
        if not isinstance(events, list) or not 1 <= len(events) <= MAX_EVENTS_PER_BATCH:
            raise MethodError("invalid_request", f"events must be a list of 1..{MAX_EVENTS_PER_BATCH}")
        outcome = EventStore(session.store, self.clock).ingest(events)
        return IngestResult(accepted=outcome.accepted, duplicates=outcome.duplicates,
                            dead_lettered=outcome.dead_lettered).model_dump(mode="json")

    def _status(self, params: dict[str, Any]) -> dict[str, Any]:
        session = self._require()
        if params:
            raise MethodError("invalid_request", "supervisor.status takes no params")
        events = TABLES["supervisor_events"]
        with session.store.engine.connect() as connection:
            count = connection.execute(select(func.count()).select_from(events)).scalar_one()
            dead = connection.execute(select(func.count()).select_from(TABLES["dead_letters"])).scalar_one()
            lag = connection.execute(select(func.max(events.c.ingested_at_us - events.c.recorded_at_us))).scalar()
        return StatusResult(mode=session.mode, store_ok=True, events=count, open_findings=0, open_proposals=0,
                            supervise_calls_today=0, dead_letters=dead,
                            max_ingest_lag_ms=max(0, (lag or 0) // 1000)).model_dump(mode="json")

    def _shutdown(self, params: dict[str, Any]) -> dict[str, Any]:
        self.running = False
        return {"ok": True}
