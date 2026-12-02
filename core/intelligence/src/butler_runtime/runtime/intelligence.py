"""Orchestrates one model call (P4.3): route (complexity tier) → prompt → budget → provider.

The server calls this for runtime.generate and runtime.stream; nothing else talks to providers.
"""

from __future__ import annotations

from collections.abc import AsyncIterator
from dataclasses import dataclass, replace

from butler_runtime.api.events import ModelEvent
from butler_runtime.api.messages import ModelRequest, ModelResponse, RequestMetadata
from butler_runtime.diagnostics import log
from butler_runtime.providers.base import CredentialSupplier
from butler_runtime.runtime.conversation import fit_to_budget
from butler_runtime.runtime.model_router import ModelRouter, Route
from butler_runtime.runtime.prompts import prompt_for_profile


@dataclass(frozen=True)
class PreparedCall:
    route: Route
    request: ModelRequest


class IntelligenceService:
    def __init__(self, router: ModelRouter) -> None:
        self.router = router

    def prepare(self, request: ModelRequest, credentials: CredentialSupplier) -> PreparedCall:
        route = self.router.resolve(request.model_profile, credentials, request.max_output_tokens, request)
        if request.instructions is None:
            prompt = prompt_for_profile(request.model_profile)
            metadata = (request.metadata or RequestMetadata()).model_copy(update={"prompt_version": prompt.version_id})
            request = request.model_copy(update={"instructions": prompt.text, "metadata": metadata})
            prompt_version = prompt.version_id
        else:
            prompt_version = (request.metadata.prompt_version if request.metadata else None) or "caller"
        caps = route.provider.capabilities(route.context.model)
        fitted = fit_to_budget(request, context_window=caps.context_window,
                               max_output_tokens=route.context.max_output_tokens)
        reasons = ",".join(route.context.route_reasons)[:64] or None
        log("route", profile=request.model_profile, provider=route.provider.name, model=route.context.model,
            reason=reasons, count=len(request.messages) - len(fitted.messages))
        context = replace(route.context, prompt_version=prompt_version)
        return PreparedCall(route=replace(route, context=context), request=fitted)

    async def generate(self, request: ModelRequest, credentials: CredentialSupplier) -> ModelResponse:
        call = self.prepare(request, credentials)
        return await call.route.provider.generate(call.request, call.route.context)

    def stream(self, request: ModelRequest, credentials: CredentialSupplier) -> AsyncIterator[ModelEvent]:
        call = self.prepare(request, credentials)
        return call.route.provider.stream(call.request, call.route.context)
