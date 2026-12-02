"""Anthropic Messages API adapter (D1) using the official SDK.

The API key is fetched per call through the host (host.credentials.get), used for one SDK
client, and dropped. SDK-level retries are disabled so retry policy and error typing stay here.

The SDK is imported lazily (it is large and slow to import) so the runtime can answer
runtime.hello immediately; __main__ pre-warms it on a background thread.
"""

from __future__ import annotations

import asyncio
import importlib
import random
from collections.abc import AsyncIterator
from types import ModuleType
from typing import Any

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent, ModelEvent, StructuredDelta, TextDelta, ToolCallDelta, UsageEvent
from butler_runtime.api.messages import ModelCapabilities, ModelRequest, ModelResponse
from butler_runtime.diagnostics import log
from butler_runtime.providers.anthropic_mapping import (
    PROVIDER,
    build_params,
    decode_tool_name,
    map_response,
)
from butler_runtime.providers.base import CallContext
from butler_runtime.providers.retry import RetryPolicy, Sleep, with_retries

TIMEOUT_S, CONNECT_TIMEOUT_S = 120.0, 5.0
_KNOWN_MODELS: dict[str, tuple[int, int]] = {  # context window, max output
    "claude-opus-5-5": (1_000_000, 128_000),
    "claude-sonnet-5-5": (1_000_000, 128_000),
    "claude-haiku-5-5": (1_000_000, 128_000),
}


def sdk() -> ModuleType:
    return importlib.import_module("anthropic")


def map_sdk_error(exc: Exception) -> RuntimeFault:
    """Most-specific first. Messages are ours; SDK text may echo request content."""
    if isinstance(exc, RuntimeFault):
        return exc
    anthropic = sdk()
    if isinstance(exc, anthropic.APITimeoutError):
        return RuntimeFault(ErrorCode.TIMEOUT)
    if isinstance(exc, anthropic.APIConnectionError):
        return RuntimeFault(ErrorCode.PROVIDER_UNAVAILABLE)
    if isinstance(exc, anthropic.AuthenticationError | anthropic.PermissionDeniedError):
        return RuntimeFault(ErrorCode.PROVIDER_AUTH)
    if isinstance(exc, anthropic.RateLimitError):
        return RuntimeFault(ErrorCode.PROVIDER_RATE_LIMITED, retry_after_ms=_retry_after_ms(exc))
    if isinstance(exc, anthropic.APIStatusError):
        if exc.status_code >= 500:
            return RuntimeFault(ErrorCode.PROVIDER_UNAVAILABLE, retry_after_ms=_retry_after_ms(exc))
        return RuntimeFault(ErrorCode.INVALID_REQUEST, "The model provider rejected the request.")
    return RuntimeFault(ErrorCode.INTERNAL)


def _retry_after_ms(exc: Any) -> int | None:
    raw = exc.response.headers.get("retry-after") if exc.response is not None else None
    try:
        return max(0, min(int(float(raw) * 1000), 3_600_000)) if raw is not None else None
    except ValueError:
        return None


class AnthropicProvider:
    name = PROVIDER

    def __init__(
        self,
        *,
        http_client: Any | None = None,
        base_url: str | None = None,
        retry: RetryPolicy | None = None,
        sleep: Sleep | None = None,
    ) -> None:
        self._http_client = http_client
        self._base_url = base_url
        self._retry = retry or RetryPolicy()
        self._sleep = sleep

    def capabilities(self, model: str) -> ModelCapabilities:
        window, max_out = _KNOWN_MODELS.get(model, (None, None))
        return ModelCapabilities(
            provider=PROVIDER,
            model=model,
            streaming=True,
            structured_output=True,
            tool_calling=True,
            vision=True,
            reasoning=True,
            context_window=window,
            max_output_tokens=max_out,
        )

    async def _client(self, ctx: CallContext) -> Any:
        try:
            secret = await ctx.credentials(PROVIDER)
        except RuntimeFault:
            raise
        except Exception as exc:
            raise RuntimeFault(ErrorCode.PROVIDER_AUTH, "No key is available for the model provider.") from exc
        anthropic = await asyncio.to_thread(sdk)  # never block the event loop on the first import
        timeout = anthropic.Timeout(TIMEOUT_S, connect=CONNECT_TIMEOUT_S)
        kwargs: dict[str, Any] = {"api_key": secret, "max_retries": 0, "timeout": timeout}
        if self._http_client is not None:
            kwargs["http_client"] = self._http_client
        if self._base_url is not None:
            kwargs["base_url"] = self._base_url
        return anthropic.AsyncAnthropic(**kwargs)

    async def _release(self, client: Any) -> None:
        """Close per-call clients (sockets and the key in their headers). Injected HTTP clients stay open."""
        if self._http_client is None:
            try:
                await client.close()
            except Exception as exc:
                log("client_close_error", error_class=type(exc).__name__)

    def _retry_kwargs(self) -> dict[str, Any]:
        return {"sleep": self._sleep} if self._sleep is not None else {}

    async def generate(self, request: ModelRequest, ctx: CallContext) -> ModelResponse:
        wire = build_params(request, ctx, streaming=False)

        async def attempt() -> ModelResponse:
            client = await self._client(ctx)
            try:
                message = await client.beta.messages.create(**wire.params)
            except Exception as exc:
                raise map_sdk_error(exc) from exc
            finally:
                await self._release(client)
            return map_response(message, request, wire)

        return await with_retries(attempt, self._retry, **self._retry_kwargs())

    async def stream(self, request: ModelRequest, ctx: CallContext) -> AsyncIterator[ModelEvent]:
        wire = build_params(request, ctx, streaming=True)
        structured = request.response_schema is not None
        for attempt in range(self._retry.attempts):
            emitted = False
            client = None
            try:
                client = await self._client(ctx)
                async with client.beta.messages.stream(**wire.params) as stream:
                    tool_ids: dict[int, str] = {}
                    async for event in stream:
                        mapped = _map_stream_event(event, tool_ids, structured=structured, offered=wire.tool_names)
                        if mapped is not None:
                            emitted = True
                            yield mapped
                    final = await stream.get_final_message()
                response = map_response(final, request, wire)
                yield UsageEvent(usage=response.usage)
                yield DoneEvent(response=response)
                return
            except Exception as exc:
                fault = map_sdk_error(exc)
                if emitted or not fault.retryable or attempt == self._retry.attempts - 1:
                    raise fault from exc
            finally:
                if client is not None:
                    await self._release(client)
            await (self._sleep or asyncio.sleep)(self._retry.delay_for(attempt, fault, random.Random()))


def _map_stream_event(event: Any, tool_ids: dict[int, str], *, structured: bool,
                      offered: frozenset[str] = frozenset()) -> ModelEvent | None:
    kind = getattr(event, "type", None)
    if kind == "content_block_start":
        block = event.content_block
        if getattr(block, "type", None) == "tool_use":
            name = decode_tool_name(block.name)
            if name not in offered:
                return None  # never surface an unoffered tool; the final response is rejected anyway
            tool_ids[event.index] = block.id
            return ToolCallDelta(tool_call_id=block.id, name=name, arguments_delta="")
        return None
    if kind != "content_block_delta":
        return None
    delta = event.delta
    if delta.type == "text_delta":
        return StructuredDelta(json_delta=delta.text) if structured else TextDelta(text=delta.text)
    if delta.type == "input_json_delta" and event.index in tool_ids:
        return ToolCallDelta(tool_call_id=tool_ids[event.index], arguments_delta=delta.partial_json)
    return None

