"""Gemini adapter (fast tier option, e.g. Gemini Flash) using the official google-genai SDK.

Same contract as the Anthropic adapter: key fetched per call from the host (Keychain), SDK
retries off, typed errors, validated structured output, tools are proposals only.
The SDK is imported lazily so the runtime handshake never waits for it.
"""

from __future__ import annotations

import asyncio
import importlib
import json
import random
from collections.abc import AsyncIterator
from typing import Any

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent, ModelEvent, StructuredDelta, TextDelta, ToolCallDelta, UsageEvent
from butler_runtime.api.messages import ModelCapabilities, ModelRequest, ModelResponse, Usage
from butler_runtime.providers.base import CallContext
from butler_runtime.providers.gemini_mapping import (
    PROVIDER,
    build_request,
    candidate_parts,
    finish_reason,
    map_response,
    map_usage,
    split_parts,
)
from butler_runtime.providers.retry import RetryPolicy, Sleep, with_retries

TIMEOUT_MS = 120_000
_KNOWN_MODELS: dict[str, tuple[int, int]] = {"gemini-2.5-flash": (1_048_576, 65_536)}


def _sdk() -> Any:
    return importlib.import_module("google.genai")


def map_sdk_error(exc: Exception) -> RuntimeFault:
    if isinstance(exc, RuntimeFault):
        return exc
    errors = importlib.import_module("google.genai.errors")
    httpx2 = importlib.import_module("httpx2")
    if isinstance(exc, httpx2.TimeoutException):
        return RuntimeFault(ErrorCode.TIMEOUT)
    if isinstance(exc, httpx2.TransportError):
        return RuntimeFault(ErrorCode.PROVIDER_UNAVAILABLE)
    if isinstance(exc, errors.APIError):
        code = getattr(exc, "code", None) or 0
        text = f"{getattr(exc, 'status', '')} {getattr(exc, 'message', '')}"
        if code in (401, 403) or (code == 400 and "API key" in text):
            return RuntimeFault(ErrorCode.PROVIDER_AUTH)
        if code == 429:
            return RuntimeFault(ErrorCode.PROVIDER_RATE_LIMITED)
        if code >= 500:
            return RuntimeFault(ErrorCode.PROVIDER_UNAVAILABLE)
        return RuntimeFault(ErrorCode.INVALID_REQUEST, "The model provider rejected the request.")
    return RuntimeFault(ErrorCode.INTERNAL)


class GeminiProvider:
    name = PROVIDER

    def __init__(self, *, http_client: Any | None = None, retry: RetryPolicy | None = None,
                 sleep: Sleep | None = None) -> None:
        self._http_client = http_client
        self._retry = retry or RetryPolicy()
        self._sleep = sleep

    def capabilities(self, model: str) -> ModelCapabilities:
        window, max_out = _KNOWN_MODELS.get(model, (None, None))
        return ModelCapabilities(provider=PROVIDER, model=model, streaming=True, structured_output=True,
                                 tool_calling=True, vision=True, reasoning=True, context_window=window,
                                 max_output_tokens=max_out)

    async def _client(self, ctx: CallContext) -> Any:
        try:
            secret = await ctx.credentials(PROVIDER)
        except RuntimeFault:
            raise
        except Exception as exc:
            raise RuntimeFault(ErrorCode.PROVIDER_AUTH, "No key is available for the model provider.") from exc
        genai = await asyncio.to_thread(_sdk)
        options: dict[str, Any] = {"timeout": TIMEOUT_MS}
        if self._http_client is not None:
            options["httpx_async_client"] = self._http_client
        return genai.Client(**{"api_key": secret, "http_options": options})

    async def generate(self, request: ModelRequest, ctx: CallContext) -> ModelResponse:
        wire = build_request(request, ctx)

        async def attempt() -> ModelResponse:
            client = await self._client(ctx)
            try:
                raw = await client.aio.models.generate_content(model=wire.model, contents=wire.contents,
                                                               config=wire.config)
            except Exception as exc:
                raise map_sdk_error(exc) from exc
            parts, finish = candidate_parts(raw)
            text, calls = split_parts(parts)
            usage = map_usage(getattr(raw, "usage_metadata", None) or {})
            model = getattr(raw, "model_version", None) or wire.model
            return map_response(text, calls, finish_reason(finish), usage, model, request, wire)

        kwargs = {"sleep": self._sleep} if self._sleep is not None else {}
        return await with_retries(attempt, self._retry, **kwargs)

    async def stream(self, request: ModelRequest, ctx: CallContext) -> AsyncIterator[ModelEvent]:
        wire = build_request(request, ctx)
        structured = request.response_schema is not None
        for attempt in range(self._retry.attempts):
            emitted = False
            try:
                client = await self._client(ctx)
                texts: list[str] = []
                calls: list[tuple[str | None, str, Any]] = []
                finish: Any = None
                usage = Usage(input_tokens=0, output_tokens=0)
                model = wire.model
                chunks = await client.aio.models.generate_content_stream(
                    model=wire.model, contents=wire.contents, config=wire.config)
                async for chunk in chunks:
                    parts, chunk_finish = candidate_parts(chunk)
                    finish = chunk_finish or finish
                    if getattr(chunk, "usage_metadata", None) is not None:
                        usage = map_usage(chunk.usage_metadata)
                    model = getattr(chunk, "model_version", None) or model
                    text, chunk_calls = split_parts(parts)
                    if text:
                        texts.append(text)
                        emitted = True
                        yield StructuredDelta(json_delta=text) if structured else TextDelta(text=text)
                    for call_id, name, args in chunk_calls:
                        calls.append((call_id, name, args))
                        if name in wire.tool_names:
                            emitted = True
                            yield ToolCallDelta(tool_call_id=call_id or f"call-{len(calls)}", name=name,
                                                arguments_delta=_json(args))
                response = map_response("".join(texts), calls, finish_reason(finish), usage, model, request, wire)
                yield UsageEvent(usage=response.usage)
                yield DoneEvent(response=response)
                return
            except Exception as exc:
                fault = map_sdk_error(exc)
                if emitted or not fault.retryable or attempt == self._retry.attempts - 1:
                    raise fault from exc
            await (self._sleep or asyncio.sleep)(self._retry.delay_for(attempt, fault, random.Random()))


def _json(value: Any) -> str:
    return json.dumps(value, separators=(",", ":"))
