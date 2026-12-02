"""Wraps any ModelProvider with one LLM span per call (generate or stream)."""

from __future__ import annotations

import asyncio
import time
from collections.abc import AsyncIterator, Callable
from typing import Any

from butler_runtime import __version__
from butler_runtime.api.errors import RuntimeFault
from butler_runtime.api.events import DoneEvent, ModelEvent, StructuredDelta, TextDelta, ToolCallDelta
from butler_runtime.api.messages import ModelCapabilities, ModelRequest, ModelResponse
from butler_runtime.observability.tracing import TraceSink, TraceSpan, request_inputs, response_outputs
from butler_runtime.providers.base import CallContext, ModelProvider

_FIRST_TOKEN_EVENTS = (TextDelta, StructuredDelta, ToolCallDelta)


def _error_label(exc: BaseException) -> str:
    if isinstance(exc, RuntimeFault):
        return exc.code.value
    if isinstance(exc, asyncio.CancelledError | GeneratorExit):
        return "cancelled"
    return type(exc).__name__


class TracedProvider:
    def __init__(self, inner: ModelProvider, sink: TraceSink, clock: Callable[[], float] = time.monotonic) -> None:
        self._inner = inner
        self._sink = sink
        self._clock = clock
        self.name = inner.name

    def capabilities(self, model: str) -> ModelCapabilities:
        return self._inner.capabilities(model)

    def _start(self, request: ModelRequest, ctx: CallContext, method: str) -> TraceSpan:
        meta = request.metadata
        metadata: dict[str, Any] = {
            "ls_provider": self._inner.name,
            "ls_model_name": ctx.model,
            "method": method,
            "profile": request.model_profile,
            "request_id": request.request_id,
            "effort": ctx.effort,
            "max_output_tokens": ctx.max_output_tokens,
            "runtime_version": __version__,
            "prompt_version": meta.prompt_version if meta else None,
            "session_id": meta.session_id if meta else None,
            "context_ref_ids": list(meta.context_ref_ids or ()) if meta else [],
        }
        return self._sink.start_llm_span(
            name=f"{self._inner.name}.{method}",
            inputs=request_inputs(request, include_content=self._sink.include_content),
            metadata={k: v for k, v in metadata.items() if v is not None},
            tags=["butler-runtime", f"profile:{request.model_profile}", f"provider:{self._inner.name}"],
        )

    def _finish(self, span: TraceSpan, response: ModelResponse, started: float, extra: dict[str, Any]) -> None:
        span.end(
            outputs=response_outputs(response, include_content=self._sink.include_content),
            metadata={"latency_ms": int((self._clock() - started) * 1000), **extra},
        )

    async def generate(self, request: ModelRequest, ctx: CallContext) -> ModelResponse:
        if not await self._sink.prepare():
            return await self._inner.generate(request, ctx)
        span = self._start(request, ctx, "generate")
        started = self._clock()
        try:
            response = await self._inner.generate(request, ctx)
        except BaseException as exc:
            span.end(error=_error_label(exc), metadata={"latency_ms": int((self._clock() - started) * 1000)})
            raise
        self._finish(span, response, started, {})
        return response

    async def stream(self, request: ModelRequest, ctx: CallContext) -> AsyncIterator[ModelEvent]:
        if not await self._sink.prepare():
            async for event in self._inner.stream(request, ctx):
                yield event
            return
        span = self._start(request, ctx, "stream")
        started = self._clock()
        first_token_ms: int | None = None
        deltas = 0
        try:
            async for event in self._inner.stream(request, ctx):
                if isinstance(event, _FIRST_TOKEN_EVENTS):
                    deltas += 1
                    if first_token_ms is None:
                        first_token_ms = int((self._clock() - started) * 1000)
                if isinstance(event, DoneEvent):
                    extra: dict[str, Any] = {"deltas": deltas}
                    if first_token_ms is not None:
                        extra["first_token_ms"] = first_token_ms
                    self._finish(span, event.response, started, extra)
                yield event
        except BaseException as exc:
            span.end(error=_error_label(exc), metadata={"latency_ms": int((self._clock() - started) * 1000),
                                                       "deltas": deltas})
            raise
