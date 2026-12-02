---
title: "Provider interface"
status: proposed
updated: 2026-12-02
---

# Provider interface

```python
class ModelProvider(Protocol):
    name: str
    async def generate(self, request: ModelRequest, ctx: CallContext) -> ModelResponse: ...
    def stream(self, request: ModelRequest, ctx: CallContext) -> AsyncIterator[ModelEvent]: ...
    def capabilities(self, model: str) -> ModelCapabilities: ...
```

`CallContext` carries the resolved model id and a credential **supplier**: an async callable that asks the host through `host.credentials.get`. Providers never read keys from the environment or from disk.

## Rules

- **Butler owns the history.** Every request carries the full, budgeted list of turns. Provider-side conversation storage is never used (ADR-0002).
- **Don't flatten differences.** Each adapter reports `ModelCapabilities` per model. Callers check the capability before relying on structured output, tools, or vision.
- **Structured output is validated.** If `responseSchema` is set, the adapter validates the model's JSON with `jsonschema`. On failure it raises `schema_violation`. Unvalidated JSON is never passed through.
- **Typed errors.** Provider SDK and HTTP errors map onto `RuntimeError` codes: 401/403 → `provider_auth`, 429 → `provider_rate_limited`, 5xx or connection errors → `provider_unavailable`, 400 → `invalid_request`, timeouts → `timeout`.
- **Bounded retries.** Retries apply only to `provider_rate_limited` and `provider_unavailable`, using full-jitter exponential backoff (default 3 attempts, 0.5 s base, 8 s cap). A `retry-after` header is honoured up to the cap. Streams are retried only before the first event has been emitted.
- **Profiles, not model ids.** Call sites ask for `chat.default` or `extract.structured`. `runtime/model_router.py` maps the profile to a provider and model from config.

## Adapters

| Adapter | Status | Notes |
|---|---|---|
| `fake` | Done | Deterministic and scripted. Used by every downstream test and by the Swift integration tests. |
| `anthropic` | Done (D1) | Messages API through the official `anthropic` SDK. Tests use an `httpx.MockTransport`, with no live network. |
| `openai`, `ollama` | Later | Not built until the first adapter is proven in the pilot. |

## Manual check

```sh
cd core/intelligence
uv run python -m butler_runtime.dev_call "Say hello"
```

`dev_call` is a developer-only harness. It reads keys from the login Keychain (service `com.metacogna.butler`) through `/usr/bin/security`, never from files or argv, and Butler for Mac never uses it.
