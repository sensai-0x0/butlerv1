"""The runtime side of the stdio protocol: read frames, dispatch, reply. Fails closed, never crashes."""

from __future__ import annotations

import asyncio
import json
import time
from dataclasses import dataclass, field
from typing import Any

from butler_runtime import __version__
from butler_runtime.api.call_context import current_request_id
from butler_runtime.api.envelope import (
    PROTOCOL_VERSION,
    SUPPORTED_VERSIONS,
    ErrorFrame,
    EventFrame,
    Request,
    Response,
    error_frame,
    event_frame,
    parse_envelope,
    recover_id,
    result_frame,
)
from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent
from butler_runtime.api.framing import FrameSink, FramingError, read_frame
from butler_runtime.api.host_client import HostClient
from butler_runtime.api.messages import ModelRequest
from butler_runtime.api.methods import (
    CancelParams,
    CancelResult,
    GenerateParams,
    GenerateResult,
    HelloParams,
    HelloResult,
    Method,
    Ok,
)
from butler_runtime.diagnostics import log
from butler_runtime.orchestration.turn_supervision import TurnSupervision
from butler_runtime.runtime.intelligence import AdvertisedHost, IntelligenceService
from butler_runtime.runtime.model_router import ModelRouter

MAX_IN_FLIGHT = 16


@dataclass
class ServerStats:
    frames_in: int = 0
    dropped: int = 0
    errors_sent: int = 0
    by_code: dict[str, int] = field(default_factory=dict)


class RuntimeServer:
    def __init__(self, router: ModelRouter, sink: FrameSink, host: HostClient | None = None) -> None:
        self._router = router
        self._intelligence = TurnSupervision(IntelligenceService(router))
        self._sink = sink
        self.host = host or HostClient(sink)
        self._host_view = AdvertisedHost(self.host, frozenset())
        self._tasks: dict[str, asyncio.Task[None]] = {}
        self._replies: set[asyncio.Task[None]] = set()
        self._handshake_done = False
        self._stopping = asyncio.Event()
        self.stats = ServerStats()

    # --- loop ------------------------------------------------------------------------------

    async def serve(self, reader: asyncio.StreamReader) -> int:
        """Run until EOF, shutdown, or an unrecoverable framing error. Returns an exit code."""
        exit_code = 0
        while not self._stopping.is_set():
            try:
                body = await read_frame(reader)
            except FramingError as exc:
                log("framing_error", reason=str(exc)[:64])
                exit_code = 2
                break
            if body is None:
                break
            self.stats.frames_in += 1
            await self.handle_frame(body)
        await self._drain()
        return exit_code

    async def handle_frame(self, body: bytes) -> None:
        try:
            raw: Any = json.loads(body)
        except (UnicodeDecodeError, json.JSONDecodeError, RecursionError, ValueError):
            await self._send_error(RuntimeFault(ErrorCode.INVALID_REQUEST, "Frame was not valid JSON."), None)
            return
        try:
            envelope = parse_envelope(raw)
        except RuntimeFault as fault:
            await self._send_error(fault, recover_id(raw))
            return
        if isinstance(envelope, Response | ErrorFrame):
            if not self.host.resolve(envelope):
                self.stats.dropped += 1
        elif isinstance(envelope, EventFrame):
            self.stats.dropped += 1  # the host never streams to the runtime
        else:
            await self._accept(envelope)

    async def _accept(self, request: Request) -> None:
        if request.method in (Method.CREDENTIALS_GET, Method.MEMORY_SEARCH, Method.TOOL_PROPOSE):
            await self._send_error(RuntimeFault(ErrorCode.INVALID_REQUEST, "That method is served by the host."),
                                   request.id)
            return
        if request.method is Method.HELLO:
            await self._hello(request)
            return
        if not self._handshake_done:
            await self._send_error(RuntimeFault(ErrorCode.INVALID_REQUEST, "Send runtime.hello first."), request.id)
            return
        if request.method is Method.PING:
            await self._send_result(request.id, Ok().to_wire())
        elif request.method is Method.CANCEL:
            assert isinstance(request.params, CancelParams)
            cancelled = self.cancel(request.params.target_id)
            await self._send_result(request.id, CancelResult(cancelled=cancelled).to_wire())
        elif request.method is Method.SHUTDOWN:
            await self._shutdown(request)
        else:
            self._spawn(request)

    # --- handlers --------------------------------------------------------------------------

    async def _hello(self, request: Request) -> None:
        assert isinstance(request.params, HelloParams)
        common = SUPPORTED_VERSIONS.intersection(request.params.supported_versions)
        if not common:
            await self._send_error(RuntimeFault(ErrorCode.UNSUPPORTED_VERSION), request.id)
            return
        self._handshake_done = True
        self._host_view = AdvertisedHost(self.host, frozenset(request.params.host_features or ()))
        result = HelloResult(
            protocol_version=max(common),
            runtime_version=__version__,
            capabilities=self._router.capabilities(),
            bundle_version=self._router.active_behaviour().version,
        )
        log("hello", version=request.params.host.version)
        await self._send_result(request.id, result.to_wire())

    def _spawn(self, request: Request) -> None:
        if request.id in self._tasks:
            self._reply_later(RuntimeFault(ErrorCode.INVALID_REQUEST, "A request with this id is already running."),
                              request.id)
            return
        if len(self._tasks) >= MAX_IN_FLIGHT:
            self._reply_later(RuntimeFault(ErrorCode.PROVIDER_RATE_LIMITED, "Too many requests are running."),
                              request.id)
            return
        task = asyncio.create_task(self._run_model_call(request))
        self._tasks[request.id] = task
        task.add_done_callback(lambda t, rid=request.id: self._on_task_done(rid, t))

    def _on_task_done(self, request_id: str, task: asyncio.Task[None]) -> None:
        self._tasks.pop(request_id, None)
        if task.cancelled():
            # Cancelled before its body ran, so it never replied. Every request gets a terminal frame.
            self._reply_later(RuntimeFault(ErrorCode.CANCELLED), request_id)

    def _reply_later(self, fault: RuntimeFault, in_reply_to: str) -> None:
        task = asyncio.create_task(self._send_error(fault, in_reply_to))
        self._replies.add(task)
        task.add_done_callback(self._replies.discard)

    async def _run_model_call(self, request: Request) -> None:
        assert isinstance(request.params, GenerateParams)
        model_request = request.params.request
        current_request_id.set(model_request.request_id)  # this task's context only
        started = time.monotonic()
        try:
            timeout_s = request.deadline_ms / 1000 if request.deadline_ms else None
            async with asyncio.timeout(timeout_s):
                if request.method is Method.STREAM:
                    await self._stream(request.id, model_request)
                else:
                    await self._generate(request.id, model_request)
            log("call_done", method=request.method.value, profile=model_request.model_profile,
                latency_ms=int((time.monotonic() - started) * 1000))
        except TimeoutError:
            await self._send_error(RuntimeFault(ErrorCode.TIMEOUT), request.id)
        except asyncio.CancelledError:
            await asyncio.shield(self._send_error(RuntimeFault(ErrorCode.CANCELLED), request.id))
        except RuntimeFault as fault:
            await self._send_error(fault, request.id)
        except Exception as exc:  # never crash the loop; log class only
            log("internal_error", error_class=type(exc).__name__)
            await self._send_error(RuntimeFault(ErrorCode.INTERNAL), request.id)

    async def _generate(self, request_id: str, model_request: ModelRequest) -> None:
        response = await self._intelligence.generate(model_request, self._host_view)
        await self._send_result(request_id, GenerateResult(response=response).to_wire())

    async def _stream(self, request_id: str, model_request: ModelRequest) -> None:
        async for event in self._intelligence.stream(model_request, self._host_view):
            if isinstance(event, DoneEvent):
                await self._send_result(request_id, GenerateResult(response=event.response).to_wire())
                return
            await self._sink.send(event_frame(request_id, event))
        raise RuntimeFault(ErrorCode.INTERNAL, "The model stream ended without a result.")

    def cancel(self, target_id: str) -> bool:
        task = self._tasks.get(target_id)
        if task is None or task.done():
            return False
        task.cancel()
        return True

    async def _shutdown(self, request: Request) -> None:
        for request_id in list(self._tasks):
            self.cancel(request_id)
        await self._drain()
        self.host.fail_all(RuntimeFault(ErrorCode.CANCELLED))
        await self._send_result(request.id, Ok().to_wire())
        self._stopping.set()

    async def _drain(self) -> None:
        pending = [*self._tasks.values(), *self._replies]
        if pending:
            await asyncio.gather(*pending, return_exceptions=True)

    # --- output ----------------------------------------------------------------------------

    async def _send_result(self, in_reply_to: str, result: dict[str, Any]) -> None:
        try:
            await self._sink.send(result_frame(in_reply_to, result))
        except FramingError:
            await self._send_error(RuntimeFault(ErrorCode.INTERNAL, "The result was too large to send."), in_reply_to)

    async def _send_error(self, fault: RuntimeFault, in_reply_to: str | None) -> None:
        self.stats.errors_sent += 1
        self.stats.by_code[fault.code.value] = self.stats.by_code.get(fault.code.value, 0) + 1
        log("error_sent", code=fault.code.value)
        await self._sink.send(error_frame(fault, in_reply_to))


__all__ = ["PROTOCOL_VERSION", "RuntimeServer"]
