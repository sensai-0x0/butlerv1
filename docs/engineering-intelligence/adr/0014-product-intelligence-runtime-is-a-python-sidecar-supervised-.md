# ADR-0014: Product intelligence runtime is a Python sidecar supervised by Butler for Mac

- **Status:** Proposed
- **Date:** 2026-12-02
- **Deciders:** _pending human review_

## Context

Butler needs a product-side LLM runtime (conversation, structured outputs, tool proposals, goal planning) per docs/llm-implementation.md. Python has the strongest LLM SDK and eval ecosystem, but Butler.app (Swift) already owns permissions, consent, Keychain credentials, encrypted storage, and tool execution. The runtime must not become a second authority.

## Decision

Run the runtime as a Python 3.12 process (core/intelligence, package butler_runtime) spawned and supervised by Butler.app over stdio. Frames reuse the bridge framing (4-byte little-endian uint32 length prefix + UTF-8 JSON, <=1 MiB, non-zero) and carry a JSON-RPC 2.0-shaped RuntimeEnvelope (shared/schemas/runtime/). Stdout carries frames only; diagnostics go to stderr with shape, not content. Swift stays the sole OS, permission, credential, storage, and execution authority: the runtime reads memory only via host.memory.search, gets credentials only via host.credentials.get, and only proposes tools via host.tool.propose. No network listener is opened. Cloud inference is off by default behind a separate, revocable consent tracked by a consent generation. D2 (packaging): dev builds launch the runtime from a uv environment; the signed-app packaging decision stays open until the pilot build.

## Consequences

Adds a Python toolchain and a second process to supervise (restart with backoff, crash-loop breaker, version handshake). All runtime/host contracts are schema-first. The CLAUDE.md Gen 3 guardrail on cloud inference is amended to allow this runtime behind consent. Packaging inside a notarized bundle is deferred.

## Alternatives considered

Swift-only runtime (rejected: weak SDK/eval ecosystem, slower iteration on prompts and evals); runtime embedded in the Chrome extension (rejected: Chrome is a thin surface and must never hold credentials); local HTTP server sidecar (rejected: repo forbids network listeners for IPC).
