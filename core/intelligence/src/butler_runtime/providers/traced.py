"""Wraps any ModelProvider with one LLM span per call (generate or stream).

Spans open lazily: only once the provider has produced a result or its first event, i.e. after the
host granted the provider credential. A call refused by policy (cloud consent off) therefore sends
nothing to the tracing backend (security review L3). Start time is back-dated to the call start.
"""

from __future__ import annotations

import asyncio
import time
import uuid
from collections.abc import AsyncIterator, Callable
from datetime import UTC, datetime
from typing import Any

from butler_runtime import __version__
from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent, ModelEvent, StructuredDelta, TextDelta, ToolCallDelta
from butler_runtime.api.messages import ModelCapabilities, ModelRequest, ModelResponse
from butler_runtime.observability.trace_contract import ModelTraceMetadata
from butler_runtime.observability.tracing import TraceSink, TraceSpan, request_inputs, response_outputs
from butler_runtime.providers.base import CallContext, ModelProvider

_FIRST_TOKEN_EVENTS = (TextDelta, StructuredDelta, ToolCallDelta)


def _error_label(exc: BaseException) -> str:
    if isinstance(exc, RuntimeFault):
        return exc.code.value
    if isinstance(exc, asyncio.CancelledError | GeneratorExit):
        return "cancelled"
    return type(exc).__name__


def _untraceable(exc: BaseException) -> bool:
    """Policy refusals mean consent is off: nothing about the call may leave the Mac."""
    return isinstance(exc, RuntimeFault) and exc.code is ErrorCode.POLICY_DENIED


class _Clock:
    def __init__(self, monotonic: Callable[[], float]) -> None:
        self._monotonic = monotonic
        self.started_at = datetime.now(UTC)
        self._started = monotonic()

    def elapsed_ms(self) -> int:
        return int((self._monotonic() - self._started) * 1000)


class TracedProvider:
    def __init__(self, inner: ModelProvider, sink: TraceSink, clock: Callable[[], float] = time.monotonic) -> None:
        self._inner = inner
        self._sink = sink
        self._clock = clock
        self.name = inner.name

    def capabilities(self, model: str) -> ModelCapabilities:
        return self._inner.capabilities(model)

    def _open(self, request: ModelRequest, ctx: CallContext, method: str, clock: _Clock) -> TraceSpan:
        meta = request.metadata
        tx_id = meta.transaction_id if meta and meta.transaction_id is not None else uuid.uuid4()
        metadata = ModelTraceMetadata(
            tx_id=tx_id,
            occurred_at=clock.started_at,
            request_id=request.request_id,
            session_id=meta.session_id if meta else None,
            method=method,  # type: ignore[arg-type]
            profile=request.model_profile,
            provider=self._inner.name,
            model=ctx.model,
            tier=ctx.tier,  # type: ignore[arg-type]
            effort=ctx.effort,
            max_output_tokens=ctx.max_output_tokens,
            route_reasons=ctx.route_reasons or None,
            prompt_version=(meta.prompt_version if meta else None) or ctx.prompt_version,
            context_ref_ids=meta.context_ref_ids if meta else None,
            runtime_version=__version__,
            content_included=self._sink.include_content,
            ls_provider=self._inner.name,
            ls_model_name=ctx.model,
        ).to_langsmith()
        tags = ["butler-runtime", f"profile:{request.model_profile}", f"provider:{self._inner.name}",
                f"model:{ctx.model}"]
        if ctx.tier is not None:
            tags.append(f"tier:{ctx.tier}")
        return self._sink.start_llm_span(
            name=f"{self._inner.name}.{method}",
            inputs=request_inputs(request, include_content=self._sink.include_content),
            metadata=metadata,
            tags=tags,
            start_time=clock.started_at,
        )

    def _finish(self, span: TraceSpan, response: ModelResponse, clock: _Clock, extra: dict[str, Any]) -> None:
        span.end(
            outputs=response_outputs(response, include_content=self._sink.include_content),
            metadata={"latency_ms": clock.elapsed_ms(), **extra},
        )

    def _fail(self, span: TraceSpan | None, request: ModelRequest, ctx: CallContext, method: str, clock: _Clock,
              exc: BaseException, extra: dict[str, Any]) -> None:
        if span is None:
            if _untraceable(exc):
                return
            span = self._open(request, ctx, method, clock)
        span.end(error=_error_label(exc), metadata={"latency_ms": clock.elapsed_ms(), **extra})

    async def generate(self, request: ModelRequest, ctx: CallContext) -> ModelResponse:
        if not await self._sink.prepare():
            return await self._inner.generate(request, ctx)
        clock = _Clock(self._clock)
        try:
            response = await self._inner.generate(request, ctx)
        except BaseException as exc:
            self._fail(None, request, ctx, "generate", clock, exc, {})
            raise
        self._finish(self._open(request, ctx, "generate", clock), response, clock, {})
        return response

    async def stream(self, request: ModelRequest, ctx: CallContext) -> AsyncIterator[ModelEvent]:
        if not await self._sink.prepare():
            async for event in self._inner.stream(request, ctx):
                yield event
            return
        clock = _Clock(self._clock)
        span: TraceSpan | None = None
        first_token_ms: int | None = None
        deltas = 0
        try:
            async for event in self._inner.stream(request, ctx):
                if span is None:
                    span = self._open(request, ctx, "stream", clock)
                if isinstance(event, _FIRST_TOKEN_EVENTS):
                    deltas += 1
                    if first_token_ms is None:
                        first_token_ms = clock.elapsed_ms()
                if isinstance(event, DoneEvent):
                    extra: dict[str, Any] = {"deltas": deltas}
                    if first_token_ms is not None:
                        extra["first_token_ms"] = first_token_ms
                    self._finish(span, event.response, clock, extra)
                yield event
        except BaseException as exc:
            self._fail(span, request, ctx, "stream", clock, exc, {"deltas": deltas})
            raise
