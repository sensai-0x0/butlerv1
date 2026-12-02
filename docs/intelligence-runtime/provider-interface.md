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
| `gemini` | Done (ADR-0006) | Official `google-genai` SDK. Serves the fast tier when chosen (Gemini Flash), and standard/deep only when no Anthropic key is saved. Tests use an `httpx2.MockTransport`. |
| `openai`, `ollama` | Later | Not built until the pilot shows a need. |

## Model routing (ADR-0006)

Call sites name a task profile. `runtime/model_router.py` maps the profile to a tier, and the tier to the first model whose provider Butler holds a key for:

| Tier | Models, in order | Used for |
|---|---|---|
| fast | `claude-haiku-5-5` at low effort, or `gemini-2.5-flash` (user setting) | `summarize.*`, `classify.*`, short simple questions |
| standard | `claude-opus-5-5` at medium effort, then `gemini-2.5-pro` | `extract.*`, `draft.*`, `critique.*`, ordinary chat |
| deep | `claude-opus-5-5` at high effort, then `gemini-2.5-pro` | `reason.*`, long or tool-heavy conversations, planning and analysis |

`runtime/complexity.py` classifies auto profiles (`chat.default`) without a model call, using:

- input size (more than 60k characters is deep)
- conversation depth (24 or more messages is deep)
- tool rounds (3 or more is deep)
- intent words: summarise, rewrite or translate point to fast; plan, compare, debug or analyse in a long prompt point to deep; drafting or explaining stays standard

`metadata.complexityHint` overrides the classifier; the Ask tab's "Use a larger model" sends `deep`. A profiles file (`--profiles`) can redefine both profiles and tiers. Every trace records the tier and the reasons for it.

## Prompts and budget

Versioned system prompts live in `butler_runtime/prompts/<family>-v<n>.md`. The runtime fills `instructions` when the caller sends none and stamps the prompt version on the call. History is trimmed oldest-first to fit the model's window (capped at 150k tokens). Trimming never splits a tool call from its result, and the kept history always starts on a plain user turn.

## Manual check

```sh
cd core/intelligence
uv run python -m butler_runtime.dev_call "Say hello"
BUTLER_RUNTIME_PROFILE=summarize.fast uv run python -m butler_runtime.dev_call "Summarize: ..."
BUTLER_RUNTIME_PROVIDERS=anthropic,gemini BUTLER_RUNTIME_FAST_PROVIDER=gemini \
  uv run python -m butler_runtime.dev_call "tl;dr this"
```

`dev_call` is a developer-only harness. It reads keys from the login Keychain (service `com.metacogna.butler`) through `/usr/bin/security`, never from files or argv, and Butler for Mac never uses it.
