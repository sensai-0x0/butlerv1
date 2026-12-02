# ADR-0015: Butler owns canonical conversation state behind a provider-neutral interface

- **Status:** Proposed
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

Providers differ: OpenAI Responses can hold server-side state, Anthropic Messages expects the caller to send history, local models hold nothing. Relying on provider-side state would lock Butler to one vendor and put user content under that vendor's retention.

## Decision

Define ModelProvider (generate, stream, get_capabilities) over ModelRequest/ModelResponse/ModelEvent/ModelCapabilities in shared/schemas/runtime/, mirrored as Pydantic v2 models. Butler always sends the full, budgeted turn history it owns; provider-side conversation storage is never used. Capability differences are kept per adapter in a capability registry rather than flattened. D1: the first activated adapter is the Anthropic Messages API; no second cloud adapter is built until the first is proven. D3: conversations are ephemeral by default; the user may Save one, and only Butler-side metadata is persisted otherwise.

## Consequences

Swift replays history to a restarted runtime. Token budgeting and truncation are Butler's job. Swapping providers is an adapter change, not an architecture change. The existing Swift GeminiLLMClient stays behind a flag until a RuntimeLLMClient reaches parity.

## Alternatives considered

Use OpenAI Responses stored conversations (rejected: vendor lock-in and retention); keep Gemini as first provider (rejected by product owner in favour of Anthropic).
