"""Deterministic scripted provider for tests and for the Swift integration suite.

Default behaviour echoes the last user text word by word. Test-only directives in the last
user text change behaviour (the fake provider is never wired to real users):

- ``#fault:<code>``  raise RuntimeFault(<code>) before any output.
- ``#slow``          wait ``slow_delay_s`` between chunks (exercises cancel and deadlines).
- ``#tool:<name>``   propose one tool call named <name> with ``{"query": "<rest>"}``.

Per-profile scripts (``profile_scripts``) override everything for that profile. The ``reflect.card`` profile has
a deterministic default: it cites every ``[n]`` in the answer, and proposes a lesson when the question contains
``#lesson``, so real-process tests exercise the card without scripting.
"""

from __future__ import annotations

import asyncio
import json
import re
from collections.abc import AsyncIterator
from dataclasses import dataclass

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent, ModelEvent, StructuredDelta, TextDelta, ToolCallDelta, UsageEvent
from butler_runtime.api.messages import (
    ModelCapabilities,
    ModelRequest,
    ModelResponse,
    TextPart,
    ToolCallProposal,
    Usage,
)
from butler_runtime.providers.base import CallContext
from butler_runtime.providers.structured import check_schema, validate_structured


@dataclass(frozen=True)
class FakeScript:
    """Overrides the echo behaviour. structured is returned verbatim as JSON text."""

    text: str | None = None
    structured: str | None = None
    tool_calls: tuple[ToolCallProposal, ...] = ()
    fault: ErrorCode | None = None


def _last_user_text(request: ModelRequest) -> str:
    for message in reversed(request.messages):
        if message.role == "user":
            texts = [p.text for p in message.content if isinstance(p, TextPart)]
            if texts:
                return " ".join(texts)
    return ""


class FakeProvider:
    name = "fake"

    def __init__(self, script: FakeScript | None = None, chunk_delay_s: float = 0.0, slow_delay_s: float = 0.2,
                 profile_scripts: dict[str, FakeScript] | None = None):
        self._script = script
        self._profile_scripts = dict(profile_scripts or {})
        self._chunk_delay_s = chunk_delay_s
        self._slow_delay_s = slow_delay_s

    def capabilities(self, model: str) -> ModelCapabilities:
        return ModelCapabilities(
            provider=self.name,
            model=model,
            streaming=True,
            structured_output=True,
            tool_calling=True,
            vision=False,
            reasoning=False,
            context_window=32_000,
            max_output_tokens=4_096,
        )

    def _plan(self, request: ModelRequest) -> tuple[FakeScript, float]:
        said = _last_user_text(request)
        delay = self._slow_delay_s if "#slow" in said else self._chunk_delay_s
        if request.model_profile in self._profile_scripts:
            return self._profile_scripts[request.model_profile], delay
        if request.model_profile == "reflect.card":
            return FakeScript(structured=_default_card(said)), 0.0
        if request.model_profile.startswith("supervise.") and request.response_schema is not None:
            empty = {name: [] for name in request.response_schema.get("required", ())}
            return FakeScript(structured=json.dumps(empty)), 0.0
        if self._script is not None:
            return self._script, delay
        if said.startswith("#fault:"):
            return FakeScript(fault=ErrorCode(said.removeprefix("#fault:").split()[0])), delay
        if said.startswith("#tool:"):
            name, _, rest = said.removeprefix("#tool:").partition(" ")
            call = ToolCallProposal(id="fake-call-1", name=name, arguments={"query": rest.strip()})
            return FakeScript(tool_calls=(call,)), delay
        return FakeScript(text=f"You said: {said.replace('#slow', '').strip()}"), delay

    def _response(self, request: ModelRequest, ctx: CallContext, script: FakeScript) -> ModelResponse:
        structured = None
        content = script.text
        if request.response_schema is not None:
            check_schema(request.response_schema)
            structured = validate_structured(script.structured, request.response_schema)
            content = None
        words = len((content or script.structured or "").split())
        return ModelResponse(
            request_id=request.request_id,
            content=content,
            structured_output=structured,
            tool_calls=script.tool_calls,
            finish_reason="tool_use" if script.tool_calls else "stop",
            usage=Usage(input_tokens=sum(len(m.content) for m in request.messages), output_tokens=words),
            provider=self.name,
            model=ctx.model,
        )

    async def generate(self, request: ModelRequest, ctx: CallContext) -> ModelResponse:
        script, delay = self._plan(request)
        if script.fault is not None:
            raise RuntimeFault(script.fault)
        if delay:
            await asyncio.sleep(delay)
        return self._response(request, ctx, script)

    async def stream(self, request: ModelRequest, ctx: CallContext) -> AsyncIterator[ModelEvent]:
        script, delay = self._plan(request)
        if script.fault is not None:
            raise RuntimeFault(script.fault)
        response = self._response(request, ctx, script)
        if script.structured is not None and request.response_schema is not None:
            for chunk in _chunks(script.structured, 8):
                await asyncio.sleep(delay)
                yield StructuredDelta(json_delta=chunk)
        for index, word in enumerate((response.content or "").split(" ") if response.content else []):
            await asyncio.sleep(delay)
            yield TextDelta(text=word if index == 0 else " " + word)
        for call in response.tool_calls:
            yield ToolCallDelta(tool_call_id=call.id, name=call.name, arguments_delta=json.dumps(call.arguments))
        yield UsageEvent(usage=response.usage)
        yield DoneEvent(response=response)


def _default_card(body: str) -> str:
    answer = body.split("<<<answer", 1)[-1].split("<<<end answer>>>", 1)[0]
    cited = sorted({int(n) for n in re.findall(r"\[(\d{1,2})\]", answer) if 1 <= int(n) <= 20})[:8]
    card: dict = {"cited": cited, "used_conversation": False, "assumptions": [],
                  "confidence": "high" if cited else "medium", "open_questions": [], "missing": ["none"]}
    if "#lesson" in body:
        card["lesson"] = {"kind": "decision", "text": "The person prefers annual pricing.", "cited": cited[:1]}
    return json.dumps(card)


def _chunks(text: str, size: int) -> list[str]:
    return [text[i : i + size] for i in range(0, len(text), size)]
