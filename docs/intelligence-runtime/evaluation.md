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

## Planned (P7)

- **Trace record** per request: ids, provider and model, prompt version, context ref ids, tool calls, latency, tokens, outcome, and error class. Shape only. Stored on the `TelemetryEvent` path.
- **Product evals**: intent classification, extraction fidelity, tool-proposal correctness, and refusal to act without approval. CI runs them against the fake provider, and the real provider runs on demand.
- **Regression thresholds** in `butler-verify-gate`: fail when a score drops below its threshold or regresses by more than 0.05.
- **Release gates**: p95 latency to first token, cancel latency, crash recovery, and accessibility of the conversation UI.
