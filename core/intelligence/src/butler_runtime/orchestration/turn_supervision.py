"""Per-turn supervision (ADR-0021). Not Butler's Supervisor (butler_supervisor): this is the runtime-side stage
that reflects on one turn and, for the Ask tab, adds a reasoning card and may propose one lesson.

Levels (RequestMetadata.supervision): none (unchanged), reflect (default; deterministic, no extra call),
card (one fast-tier reflect.card call after the answer, before done). A failed card never loses the answer.
"""

from __future__ import annotations

import asyncio
from collections.abc import AsyncIterator, Mapping
from dataclasses import dataclass
from typing import cast

from pydantic import ValidationError

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent, ModelEvent
from butler_runtime.api.messages import ModelRequest, ModelResponse, TextPart, ToolCallProposal, Usage
from butler_runtime.api.supervision import (
    CardStatus,
    LessonOutcome,
    LessonProposal,
    ReasoningCard,
    ReflectionCardOutput,
    SupervisionLevel,
)
from butler_runtime.diagnostics import log
from butler_runtime.orchestration import reasoning_card, reflection
from butler_runtime.runtime.intelligence import HostServices, IntelligenceService, PreparedCall

LESSON_TOOL = "memory.note.propose"
UNSUPERVISED_FAMILIES = frozenset({"reflect"})  # the card call itself is never supervised


@dataclass(frozen=True)
class CardResult:
    card: ReasoningCard | None
    output: ReflectionCardOutput | None
    status: CardStatus
    usage: Usage | None = None


def level(request: ModelRequest, defaults: Mapping[str, str] | None = None) -> SupervisionLevel:
    """The request's level; otherwise the behaviour bundle's default for its family; otherwise reflect."""
    family = request.model_profile.split(".", 1)[0]
    if family in UNSUPERVISED_FAMILIES:
        return "none"
    chosen = (request.metadata.supervision if request.metadata else None) or (defaults or {}).get(family)
    return cast(SupervisionLevel, chosen or "reflect")


def _question(request: ModelRequest) -> str:
    for message in reversed(request.messages):
        if message.role == "user":
            return " ".join(p.text for p in message.content if isinstance(p, TextPart))
    return ""


def _history_turns(request: ModelRequest) -> int:
    return max(0, sum(1 for m in request.messages if m.role == "user") - 1)


class TurnSupervision:
    def __init__(self, intelligence: IntelligenceService, card_timeout_s: float = reasoning_card.CARD_TIMEOUT_S):
        self._intelligence = intelligence
        self._card_timeout_s = card_timeout_s

    async def generate(self, request: ModelRequest, host: HostServices) -> ModelResponse:
        call = await self._intelligence.prepare(request, host)
        response = await self._intelligence.run_generate(call, host)
        return await self._supervise(request, call, response, host)

    async def stream(self, request: ModelRequest, host: HostServices) -> AsyncIterator[ModelEvent]:
        call = await self._intelligence.prepare(request, host)
        async for event in self._intelligence.run_stream(call, host):
            if isinstance(event, DoneEvent):  # hold done back until supervision has finished
                yield DoneEvent(response=await self._supervise(request, call, event.response, host))
            else:
                yield event

    async def _supervise(self, request: ModelRequest, call: PreparedCall, response: ModelResponse,
                         host: HostServices) -> ModelResponse:
        mode = level(request, self._intelligence.router.active_behaviour().supervision_defaults)
        if mode == "none":
            return response
        result = CardResult(None, None, "skipped")
        if mode == "card" and response.content and response.finish_reason not in {"refusal", "cancelled"}:
            result = await self._card(request, call, response, host)
        lesson = await self._lesson(request, call, result.output, host) if result.output else "none"
        reflection_ = reflection.build(response.content, call.context, card=result.card, output=result.output,
                                       card_status=result.status, lesson_outcome=lesson)
        usage = response.usage
        if result.usage is not None:
            usage = Usage(input_tokens=usage.input_tokens + result.usage.input_tokens,
                          output_tokens=usage.output_tokens + result.usage.output_tokens)
        log("supervision", profile=request.model_profile, reason=f"{mode}:{result.status}:{lesson}")
        return response.model_copy(update={"card": result.card, "reflection": reflection_, "usage": usage})

    async def _card(self, request: ModelRequest, call: PreparedCall, response: ModelResponse,
                    host: HostServices) -> CardResult:
        items, turns = call.context.items, _history_turns(request)
        card_req = reasoning_card.card_request(request.request_id, _question(request), response.content or "",
                                               items, turns)
        try:
            raw = await asyncio.wait_for(self._intelligence.generate(card_req, host), self._card_timeout_s)
        except TimeoutError:
            return CardResult(None, None, "timeout")
        except RuntimeFault as fault:
            return CardResult(None, None, "invalid" if fault.code is ErrorCode.SCHEMA_VIOLATION else "error")
        try:
            output = ReflectionCardOutput.model_validate(raw.structured_output or {})
        except ValidationError:
            return CardResult(None, None, "invalid", raw.usage)
        return CardResult(reasoning_card.to_card(output, items, turns), output, "ok", raw.usage)

    async def _lesson(self, request: ModelRequest, call: PreparedCall, output: ReflectionCardOutput,
                      host: HostServices) -> LessonOutcome:
        if output.lesson is None:
            return "none"
        offered = {tool.name for tool in request.tools or ()}
        if LESSON_TOOL not in offered:
            return "not_offered"
        items = call.context.items
        cited = [items[i - 1] for i in dict.fromkeys(output.lesson.cited) if 1 <= i <= len(items)]
        if any(item.sensitivity == "sensitive" for item in cited):
            return "dropped_sensitive"
        proposal = LessonProposal(kind=output.lesson.kind, text=output.lesson.text,
                                  source_refs=tuple(dict.fromkeys(item.source_ref for item in cited)))
        call_id = f"lesson-{request.request_id}"[:128]
        try:
            result = await host.tool_propose(ToolCallProposal(id=call_id, name=LESSON_TOOL,
                                                              arguments=proposal.to_arguments()))
        except RuntimeFault:
            return "denied"
        return {"awaiting_approval": "queued", "deduplicated": "duplicate"}.get(result.status, "denied")
