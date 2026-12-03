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

## Developer tracing with LangSmith (ADR-0018)

`providers/traced.py` wraps each provider and opens one LangSmith `llm` run per `generate` or `stream` call. The run carries:

- `schema_version: 1`, a stable `tx_id` (the LangSmith trace id), and `occurred_at` for the span
- model routing: `provider`, `model`, `ls_provider`, `ls_model_name`, `profile`, `tier`, `effort`, `max_output_tokens`, `route_reasons`, `prompt_version`
- transaction identity: `request_id`, `session_id`, `context_ref_ids`, `runtime_version`
- `content_included`: false means no prompt, completion, tool argument, or context text is present
- `latency_ms`, plus `first_token_ms` and `deltas` for streams
- an error label: a `RuntimeError` code, `cancelled`, or an exception class name

The metadata contract is [shared/schemas/runtime/ModelTraceMetadata.schema.json](../../shared/schemas/runtime/ModelTraceMetadata.schema.json), mirrored by `observability/trace_contract.py`. The runtime stamps one `transactionId` per logical request and reuses it for every tool round, so all spans in a transaction share a LangSmith trace. A caller may supply `metadata.transactionId`; otherwise the runtime generates a UUID. Outputs carry `usage_metadata`, so LangSmith shows token counts. Inputs and outputs are shape-only unless content tracing is explicitly enabled.

```sh
# Debug app: copy the example and fill in your own keys. This file is gitignored and read directly
# by the app; values are served to the runtime over host.credentials.get, never via its environment.
cp .env.development.example .env.development

# Staging/production app: store the tracing key in that environment's Keychain service
# (`com.metacogna.butler`, `.staging`, or `.development`). Prefer Settings → Cloud model for provider keys.
security add-generic-password -U -T "" -s com.metacogna.butler -a butler.dev.langsmith.key -w

# The CLI harness uses its own developer service, so dev keys never share app items.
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

For the debug app, a LangSmith key in the dotenv file turns tracing on and the project defaults to `butler-runtime-dev`; set `LANGSMITH_PROJECT` to override it. The person must also have enabled cloud-inference consent. `LANGSMITH_INCLUDE_CONTENT=true` opts into prompt and completion content for that launch.

`tests/test_tracing.py` verifies the configuration without any network:

- A recording sink checks span lifecycle, redaction, error labels, and that a mid-stream cancel closes the span.
- A stub `requests.Session` behind the real `langsmith.Client` checks the endpoint, the `x-api-key` and `X-Tenant-Id` headers, the project, `run_type: llm`, `usage_metadata`, and that no prompt text is sent by default.
- Other tests check that tracing spawns no subprocess, that a LangSmith outage leaves model calls unaffected, and that the key never appears in logs.

This is separate from the Claude Code LangSmith plugin, which traces *development sessions* (`~/.claude/langsmith.json`). That plugin shares no config or keys with the runtime.

## Trace records (P7.1)

`RuntimeConnection` reports one `RuntimeCallTrace` per `generate` or `stream` call, however it ends: ok, cancelled, timeout, stale, or error with its code. `RuntimeTraceRecorder` stores each trace as a sealed `TelemetryEvent` (category `runtime.call`, `value_ms` = latency, `count` = tokens). The tags are request and session ids, profile, provider, model, tier, prompt version, tool rounds, source count, context-ref count, input and output tokens, estimated cost in micro-dollars (`RuntimeCostTable`; unpriced models are left blank), time to first event, outcome, and error code. No prompt, answer, snippet or argument text is recorded. LangSmith (ADR-0018) remains an optional developer view.

## Product evals and regression gate (P7.2, P7.3)

`core/intelligence/evals/` (see its README) has five suites: routing, context and approval run on the fake provider in CI; intent and extraction run on a real provider on demand. Run them with `python -m butler_runtime.evals`. A suite fails when it scores below `thresholds.json` or drops more than 0.05 from its previous run (`evals/results/history.jsonl`). `butler-verify-gate` runs the fake suites on every gate run.

## Resilience matrix (P7.4)

| Scenario | Expected behaviour | Covered by |
|---|---|---|
| Provider outage (connection error or 5xx) | Bounded retries, then a typed `provider_unavailable` error | `test_anthropic_provider`, `test_gemini_provider` (error mapping and retry tests) |
| Rate-limit storm | Each call gets a typed, retryable `provider_rate_limited`; total requests stay within calls × attempts; the server keeps serving | `test_resilience::test_rate_limit_storm_is_bounded_typed_and_recoverable` |
| Overload inside the runtime | More than 16 in-flight calls are shed with a typed error | `test_resilience::test_in_flight_cap_sheds_load_with_a_typed_error` |
| Sidecar crash or OOM | In-flight calls fail with `connectionLost`; the supervisor restarts with backoff; a crash loop stops at 3 | `RuntimeSupervisorTests` (crash, crash loop), `RuntimeProcessIntegrationTests::releaseGateBudgets` |
| Slow stream with a deadline | `timeout`; the runtime cancels its work | `test_server::test_deadline_expiry_is_timeout`, `RuntimeConnectionTests::timeoutFailsTypedAndCancelsRemotely` |
| Keychain locked or key missing | Typed `provider_auth`; the audit log records `keychain_error` or `missing` | `RuntimeBrokerTests::missingKeyAndKeychainErrorsAreProviderAuth` |
| Consent revoked mid-stream | Generation bump: the stream fails as stale and the runtime is told to cancel; new credential, memory and tracing requests are refused | `RuntimeBrokerTests::revocationCancelsInFlightRuntimeWork`, `revokingConsentBlocksTheNextRequest`, `IntelligenceRuntimeHostTests::runtimeFollowsConsentAndKeys` |
| Runtime writes after host exit, or host writes after runtime exit | No SIGPIPE; a typed write failure | `RuntimeHardeningTests` |
| Malformed, hostile or oversize frames | Dropped or typed `invalid_request`; the loop survives | `test_framing_and_fuzz`, `test_security_review`, `RuntimeUntrustedPeerTests` |

## Release gates (P7.7)

These rows are added to the architecture guide's release-gate table for the intelligence runtime. Fake-provider budgets are enforced in `RuntimeProcessIntegrationTests::releaseGateBudgets`. Real-provider budgets are checked by hand from the `runtime.call` traces before the pilot.

| Gate | Budget | Measured by |
|---|---|---|
| Time to first token (fake provider) | under 2 s from request | `releaseGateBudgets` |
| Time to first token (real provider, fast tier) | p95 under 2.5 s | `first_event_ms` tag on `runtime.call` traces |
| Cancel latency (Stop → stream ends) | under 500 ms | `releaseGateBudgets` |
| Crash recovery (runtime dies → ready) | under 15 s; crash-loop breaker after 3 crashes in 120 s | `releaseGateBudgets`, `RuntimeSupervisorTests` |
| Conversation UI accessibility | VoiceOver announces completion; no focus moves while streaming; Stop is reachable by keyboard (⌘.); every control has a label | Manual check with VoiceOver before the pilot (ux-reviewer) |
| Product evals | every CI suite at or above threshold, with no regression over 0.05 | `butler-verify-gate` |
| Privacy | Provider terms re-checked; sensitive memory never sent by default | `security.md` → provider privacy review, `test_context_and_tools` |
