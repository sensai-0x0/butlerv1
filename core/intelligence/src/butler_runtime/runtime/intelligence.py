"""Orchestrates one model call (P4.3, P5): route (complexity tier) → prompt → context from Butler's
memory → budget → provider, then resolves tool proposals through the host until the model answers.

The server calls this for runtime.generate and runtime.stream; nothing else talks to providers.
"""

from __future__ import annotations

import uuid
from collections.abc import AsyncIterator
from dataclasses import dataclass, field, replace
from typing import Protocol

from butler_runtime.api.errors import ErrorCode, RuntimeFault
from butler_runtime.api.events import DoneEvent, ModelEvent
from butler_runtime.api.messages import ModelRequest, ModelResponse, RequestMetadata, SourceRef, ToolCallProposal, Usage
from butler_runtime.api.methods import MemorySearchResult, ToolProposeResult
from butler_runtime.api.supervision import SearchableMemoryTier
from butler_runtime.diagnostics import log
from butler_runtime.orchestration.retrieval_plan import plan
from butler_runtime.orchestration.tool_coordinator import MAX_TOOL_ROUNDS, resolve_round
from butler_runtime.runtime.context_builder import ContextPackage, assemble
from butler_runtime.runtime.conversation import fit_to_budget
from butler_runtime.runtime.model_router import ModelRouter, Route
from butler_runtime.runtime.prompts import prompt_for_profile


class HostServices(Protocol):
    """What the runtime may ask of Butler for Mac (the HostClient implements it)."""

    async def credentials(self, provider: str) -> str: ...

    async def memory_search(self, query: str, limit: int,
                            tiers: tuple[SearchableMemoryTier, ...] | None = None) -> MemorySearchResult: ...

    async def tool_propose(self, call: ToolCallProposal) -> ToolProposeResult: ...


class CredentialsOnlyHost:
    """For callers without a Butler host (the developer CLI): no memory, no tools."""

    def __init__(self, credentials) -> None:  # type: ignore[no-untyped-def]
        self.credentials = credentials

    async def memory_search(self, query: str, limit: int,
                            tiers: tuple[SearchableMemoryTier, ...] | None = None) -> MemorySearchResult:
        raise RuntimeFault(ErrorCode.POLICY_DENIED, "Memory is not available here.")

    async def tool_propose(self, call: ToolCallProposal) -> ToolProposeResult:
        raise RuntimeFault(ErrorCode.POLICY_DENIED, "Tools are not available here.")


class AdvertisedHost:
    """Exposes only the host.* features the host advertised in runtime.hello; others are refused locally."""

    def __init__(self, host: HostServices, features: frozenset[str]) -> None:
        self._host = host
        self.features = features
        self.credentials = host.credentials

    async def memory_search(self, query: str, limit: int,
                            tiers: tuple[SearchableMemoryTier, ...] | None = None) -> MemorySearchResult:
        if "memory.search" not in self.features:
            raise RuntimeFault(ErrorCode.POLICY_DENIED, "The host does not serve memory.")
        return await self._host.memory_search(query, limit, tiers)

    async def tool_propose(self, call: ToolCallProposal) -> ToolProposeResult:
        if "tool.propose" not in self.features:
            raise RuntimeFault(ErrorCode.POLICY_DENIED, "The host does not serve tools.")
        return await self._host.tool_propose(call)


@dataclass(frozen=True)
class PreparedCall:
    route: Route
    request: ModelRequest
    context: ContextPackage = field(default_factory=ContextPackage.empty)

    @property
    def sources(self) -> tuple[SourceRef, ...]:
        return self.context.sources


def _add(total: Usage, more: Usage) -> Usage:
    return Usage(input_tokens=total.input_tokens + more.input_tokens,
                 output_tokens=total.output_tokens + more.output_tokens)


class IntelligenceService:
    def __init__(self, router: ModelRouter) -> None:
        self.router = router

    async def prepare(self, request: ModelRequest, host: HostServices) -> PreparedCall:
        route = self.router.resolve(request.model_profile, host.credentials, request.max_output_tokens, request)
        behaviour = self.router.active_behaviour()
        retrieval = plan(request, behaviour.family_tiers, behaviour.per_tier,
                         procedural_cues=behaviour.procedural_cues, episodic_cues=behaviour.episodic_cues)
        context = await assemble(request, host.memory_search, retrieval)
        metadata = request.metadata or RequestMetadata()
        metadata_updates: dict[str, object] = {}
        if metadata.transaction_id is None:
            metadata_updates["transaction_id"] = uuid.uuid4()
        if request.instructions is None:
            prompt = prompt_for_profile(request.model_profile, behaviour.prompt_versions)
            metadata_updates["prompt_version"] = prompt.version_id
            request = request.model_copy(update={"instructions": prompt.text})
            prompt_version = prompt.version_id
        else:
            prompt_version = metadata.prompt_version or "caller"
        if metadata_updates:
            metadata = metadata.model_copy(update=metadata_updates)
        if request.metadata is not metadata:
            request = request.model_copy(update={"metadata": metadata})
        if context.block:
            request = request.model_copy(update={"instructions": f"{request.instructions}\n\n{context.block}"})
        caps = route.provider.capabilities(route.context.model)
        fitted = fit_to_budget(request, context_window=caps.context_window,
                               max_output_tokens=route.context.max_output_tokens)
        reasons = ",".join(route.context.route_reasons)[:64] or None
        log("route", profile=request.model_profile, provider=route.provider.name, model=route.context.model,
            reason=reasons, count=len(request.messages) - len(fitted.messages))
        context_ctx = replace(route.context, prompt_version=prompt_version)
        return PreparedCall(route=replace(route, context=context_ctx), request=fitted, context=context)

    def _stamp(self, response: ModelResponse, call: PreparedCall, usage: Usage, rounds: int) -> ModelResponse:
        ctx = call.route.context
        return response.model_copy(update={
            "sources": call.sources or None,
            "tier": ctx.tier,
            "prompt_version": ctx.prompt_version,
            "tool_rounds": rounds or None,
            "usage": usage,
            "bundle_version": self.router.active_behaviour().version,
        })

    async def generate(self, request: ModelRequest, host: HostServices) -> ModelResponse:
        return await self.run_generate(await self.prepare(request, host), host)

    async def stream(self, request: ModelRequest, host: HostServices) -> AsyncIterator[ModelEvent]:
        async for event in self.run_stream(await self.prepare(request, host), host):
            yield event

    async def run_generate(self, call: PreparedCall, host: HostServices) -> ModelResponse:
        current, usage = call.request, Usage(input_tokens=0, output_tokens=0)
        for rounds in range(MAX_TOOL_ROUNDS + 1):
            response = await call.route.provider.generate(current, call.route.context)
            usage = _add(usage, response.usage)
            if not response.tool_calls or rounds == MAX_TOOL_ROUNDS:
                return self._stamp(response, call, usage, rounds)
            assistant, results = await resolve_round(response, host.tool_propose)
            current = current.model_copy(update={"messages": (*current.messages, assistant, results)})
        raise AssertionError("unreachable")  # pragma: no cover

    async def run_stream(self, call: PreparedCall, host: HostServices) -> AsyncIterator[ModelEvent]:
        current, usage = call.request, Usage(input_tokens=0, output_tokens=0)
        for rounds in range(MAX_TOOL_ROUNDS + 1):
            final: ModelResponse | None = None
            async for event in call.route.provider.stream(current, call.route.context):
                if isinstance(event, DoneEvent):
                    final = event.response
                else:
                    yield event
            if final is None:
                raise RuntimeFault(ErrorCode.INTERNAL, "The model stream ended without a result.")
            usage = _add(usage, final.usage)
            if not final.tool_calls or rounds == MAX_TOOL_ROUNDS:
                yield DoneEvent(response=self._stamp(final, call, usage, rounds))
                return
            assistant, results = await resolve_round(final, host.tool_propose)
            current = current.model_copy(update={"messages": (*current.messages, assistant, results)})
