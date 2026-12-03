"""Calls from the runtime to Butler for Mac (host.* methods), correlated by frame id."""

from __future__ import annotations

import asyncio
from typing import TypeVar

from pydantic import ValidationError

from butler_runtime.api.base import WireModel
from butler_runtime.api.call_context import current_request_id
from butler_runtime.api.envelope import ErrorFrame, Response, new_id, request_frame
from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.framing import FrameSink
from butler_runtime.api.messages import ToolCallProposal
from butler_runtime.api.methods import (
    CredentialsGetParams,
    CredentialsGetResult,
    MemorySearchParams,
    MemorySearchResult,
    Method,
    ToolProposeParams,
    ToolProposeResult,
)
from butler_runtime.api.supervision import SearchableMemoryTier

R = TypeVar("R", bound=WireModel)
DEFAULT_HOST_TIMEOUT_S = 10.0


class HostClient:
    def __init__(self, sink: FrameSink, timeout_s: float = DEFAULT_HOST_TIMEOUT_S) -> None:
        self._sink = sink
        self._timeout_s = timeout_s
        self._pending: dict[str, asyncio.Future[Response | ErrorFrame]] = {}

    @property
    def pending_count(self) -> int:
        return len(self._pending)

    async def call(self, method: Method, params: WireModel, result_type: type[R]) -> R:
        frame_id = new_id()
        future: asyncio.Future[Response | ErrorFrame] = asyncio.get_running_loop().create_future()
        self._pending[frame_id] = future
        try:
            await self._sink.send(request_frame(method, params, frame_id=frame_id))
            async with asyncio.timeout(self._timeout_s):
                reply = await future
        except TimeoutError as exc:
            raise RuntimeFault(ErrorCode.TIMEOUT, "Butler for Mac did not answer in time.") from exc
        finally:
            self._pending.pop(frame_id, None)
        if isinstance(reply, ErrorFrame):
            raise RuntimeFault(reply.error.code, reply.error.message, reply.error.retry_after_ms)
        try:
            return result_type.model_validate(reply.result, by_alias=True, by_name=False)
        except ValidationError as exc:
            raise RuntimeFault(ErrorCode.INVALID_REQUEST, f"Invalid result for {method.value}.") from exc

    def resolve(self, reply: Response | ErrorFrame) -> bool:
        """Deliver a host reply. Returns False for an unknown or late reply (dropped)."""
        if reply.in_reply_to is None:
            return False
        future = self._pending.get(reply.in_reply_to)
        if future is None or future.done():
            return False
        future.set_result(reply)
        return True

    def fail_all(self, fault: RuntimeFault) -> None:
        for future in self._pending.values():
            if not future.done():
                future.set_exception(fault)

    async def memory_search(self, query: str, limit: int,
                            tiers: tuple[SearchableMemoryTier, ...] | None = None) -> MemorySearchResult:
        """Read-only, consent-scoped retrieval from Butler for Mac's store (P5.2). The runtime never opens it."""
        params = MemorySearchParams(query=query[:2000], limit=max(1, min(limit, 20)), memory_tiers=tiers or None,
                                    request_id=current_request_id.get())
        return await self.call(Method.MEMORY_SEARCH, params, MemorySearchResult)

    async def tool_propose(self, call: ToolCallProposal) -> ToolProposeResult:
        """Hands a model tool call to the Swift gate (ADR-0017); the runtime never executes anything."""
        params = ToolProposeParams(tool_call_id=call.id, name=call.name, arguments=call.arguments,
                                   request_id=current_request_id.get())
        return await self.call(Method.TOOL_PROPOSE, params, ToolProposeResult)

    async def credentials(self, provider: str) -> str:
        """Credential supplier for providers: one fetch per call, never cached (ADR-0014)."""
        result = await self.call(Method.CREDENTIALS_GET, CredentialsGetParams(provider=provider), CredentialsGetResult)
        if result.provider != provider:
            raise RuntimeFault(ErrorCode.POLICY_DENIED, "Butler for Mac returned a key for another provider.")
        return result.secret
