"""Provider-neutral model interface (ADR-0002, docs/intelligence-runtime/provider-interface.md)."""

from __future__ import annotations

from collections.abc import AsyncIterator, Awaitable, Callable
from dataclasses import dataclass
from typing import Literal, Protocol, runtime_checkable

from butler_runtime.api.events import ModelEvent
from butler_runtime.api.messages import ModelCapabilities, ModelRequest, ModelResponse

CredentialSupplier = Callable[[str], Awaitable[str]]
Effort = Literal["low", "medium", "high", "xhigh", "max"]


async def no_credentials(provider: str) -> str:  # pragma: no cover - trivial default
    raise LookupError(f"no credential supplier for {provider}")


@dataclass(frozen=True)
class CallContext:
    """Per-call inputs resolved by the router. Credentials are fetched lazily, per call, never cached."""

    model: str
    max_output_tokens: int
    effort: Effort | None = None
    credentials: CredentialSupplier = no_credentials
    tier: str | None = None  # complexity tier chosen by the router, for tracing and evaluation
    route_reasons: tuple[str, ...] = ()
    prompt_version: str | None = None


@runtime_checkable
class ModelProvider(Protocol):
    name: str

    async def generate(self, request: ModelRequest, ctx: CallContext) -> ModelResponse: ...

    def stream(self, request: ModelRequest, ctx: CallContext) -> AsyncIterator[ModelEvent]:
        """Yield deltas and end with exactly one DoneEvent; raise RuntimeFault on failure."""
        ...

    def capabilities(self, model: str) -> ModelCapabilities: ...


class CapabilityRegistry:
    """Immutable lookup of provider capabilities. Differences are kept, never flattened."""

    def __init__(self, providers: dict[str, ModelProvider]) -> None:
        self._providers = dict(providers)

    def provider(self, name: str) -> ModelProvider:
        try:
            return self._providers[name]
        except KeyError as exc:
            raise LookupError(f"provider '{name}' is not registered") from exc

    def capabilities(self, provider: str, model: str) -> ModelCapabilities:
        return self.provider(provider).capabilities(model)

    @property
    def names(self) -> tuple[str, ...]:
        return tuple(sorted(self._providers))
