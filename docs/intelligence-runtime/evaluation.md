---
title: "Runtime evaluation and observability"
status: proposed
updated: 2026-12-02
---

# Runtime evaluation and observability

Product evals live in `core/intelligence/evals/`. They are separate from `engineering-intelligence/evals/` and share no data or code with them.

## Test layers (now)

| Layer | Where | What |
|---|---|---|
| Contract | `shared/schemas/fixtures/runtime/` | Valid and invalid envelopes, checked by `validate_fixtures.py` |
| Python unit | `core/intelligence/tests/` | Models round-trip against the shared fixtures, fake provider, Anthropic mapping over mocked HTTP, retries, frame codec, dispatcher, and malformed-frame fuzzing. The 80% coverage gate applies. |
| Swift | `core/macos/Tests/ButlerIntelligenceHostTests/` | Framing round-trip, oversize rejection, timeout, cancel mid-stream, crash → restart → typed failure, and generation drop |
| Integration | Swift test that spawns the real Python runtime with the fake provider | Handshake, stream, and cancel end to end (skipped when `uv` is missing) |

## Developer tracing with LangSmith (ADR-0005)

`providers/traced.py` wraps each provider and opens one LangSmith `llm` run per `generate` or `stream` call. The run carries:

- metadata: `ls_provider`, `ls_model_name`, `profile`, `request_id`, `prompt_version`, `session_id`, `context_ref_ids`, `effort`, `runtime_version`
- `latency_ms`, plus `first_token_ms` and `deltas` for streams
- an error label: a `RuntimeError` code, `cancelled`, or an exception class name

Outputs carry `usage_metadata`, so LangSmith shows token counts. Inputs and outputs are shape-only unless `--langsmith-include-content` is passed.

```sh
# store the keys once, in your own terminal (macOS Keychain, never plaintext)
# Butler for Mac's own items (production service). Prefer Settings → Cloud model for the Anthropic key.
# -T "" trusts no app, so Butler asks you once ("Always Allow") and other processes can't read it silently.
security add-generic-password -U -T "" -s com.metacogna.butler -a butler.dev.langsmith.key -w
# The CLI harness uses its own service, so dev keys never share the production items.
security add-generic-password -U -T "" -s com.metacogna.butler.dev -a butler.provider.anthropic.key -w
security add-generic-password -U -T "" -s com.metacogna.butler.dev -a butler.dev.langsmith.key -w

# runtime spawned by a dev build (Swift: LangSmithTracingOptions → developmentUV(tracing:)); the runtime
# asks Butler for Mac for the tracing key over host.credentials.get (CredentialBroker, devTracingEnabled)
uv run --project core/intelligence --extra tracing python -m butler_runtime --provider anthropic \
  --langsmith-project butler-runtime-dev [--langsmith-workspace-id <uuid>] [--langsmith-endpoint https://...]

# one traced call from the CLI harness (reads both keys from the Keychain via /usr/bin/security)
BUTLER_RUNTIME_LANGSMITH_PROJECT=butler-runtime-dev \
  uv run --project core/intelligence --extra tracing python -m butler_runtime.dev_call "Say hello"
```

`tests/test_tracing.py` verifies the configuration without any network:

- A recording sink checks span lifecycle, redaction, error labels, and that a mid-stream cancel closes the span.
- A stub `requests.Session` behind the real `langsmith.Client` checks the endpoint, the `x-api-key` and `X-Tenant-Id` headers, the project, `run_type: llm`, `usage_metadata`, and that no prompt text is sent by default.
- Other tests check that tracing spawns no subprocess, that a LangSmith outage leaves model calls unaffected, and that the key never appears in logs.

This is separate from the Claude Code LangSmith plugin, which traces *development sessions* (`~/.claude/langsmith.json`). That plugin shares no config or keys with the runtime.

## Planned (P7)

- **Trace record** per request: ids, provider and model, prompt version, context ref ids, tool calls, latency, tokens, outcome, and error class. Shape only. Stored on the `TelemetryEvent` path.
- **Product evals**: intent classification, extraction fidelity, tool-proposal correctness, and refusal to act without approval. CI runs them against the fake provider, and the real provider runs on demand.
- **Regression thresholds** in `butler-verify-gate`: fail when a score drops below its threshold or regresses by more than 0.05.
- **Release gates**: p95 latency to first token, cancel latency, crash recovery, and accessibility of the conversation UI.
