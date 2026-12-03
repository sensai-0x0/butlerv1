---
title: "Runtime protocol"
status: proposed
updated: 2026-12-02
---

# Runtime protocol (Butler for Mac ↔ `butler_runtime`)

Canonical schemas: `shared/schemas/runtime/RuntimeEnvelope.schema.json` and `RuntimeMethods.schema.json`. Fixtures: `shared/schemas/fixtures/runtime/`.

## Framing

These are the same rules as `butler-bridge`:

- A 4-byte **little-endian** `uint32` length, then a UTF-8 JSON body.
- The length must be between 1 and 1,048,576 bytes. Anything else is a framing error: the reader closes the channel, because the stream can't be resynchronised.
- The runtime's stdout carries frames only. Its stderr carries diagnostics, which the supervisor reads and drops (shape only, never content).

## Envelope

Every frame has `protocolVersion: 1` and a unique `id`, plus exactly one of:

| Kind | Fields | Meaning |
|---|---|---|
| request | `method`, `params`, optional `sessionId`, optional `deadlineMs` | Call a method on the peer |
| response | `result`, `inReplyTo` | Success for request `inReplyTo` |
| error | `error`, optional `inReplyTo` | A typed `RuntimeError`. `inReplyTo` is omitted only when the request id couldn't be recovered. |
| event | `event`, `inReplyTo` | A stream event (`ModelEvent`) for request `inReplyTo` |

## Methods

| Method | Direction | Params → result |
|---|---|---|
| `runtime.hello` | host → runtime | `HelloParams` → `HelloResult` (with `bundleVersion`, the behaviour bundle it runs; Butler's only trusted baseline for promotions). This must be the first request. Other methods fail with `invalid_request` until it succeeds. If there is no common version, the reply is `unsupported_version`. |
| `runtime.ping` | host → runtime | `{}` → `{ok: true}` (health check) |
| `runtime.generate` | host → runtime | `{request: ModelRequest}` → `{response: ModelResponse}` |
| `runtime.stream` | host → runtime | Same params. It emits `event` frames (`text_delta`, `tool_call_delta`, `structured_delta`, `usage`), then a terminal response or error envelope. |
| `runtime.cancel` | host → runtime | `{targetId}` → `{cancelled}`. The cancelled request ends with error `cancelled`. |
| `runtime.shutdown` | host → runtime | `{}` → `{ok: true}`. In-flight requests are cancelled, then the process exits 0. |
| `host.credentials.get` | runtime → host | `{provider}` → `{provider, secret}`. Allowed only for the active provider while cloud consent is on. |
| `host.memory.search` | runtime → host | `{query, limit≤20, memoryTiers?, requestId?}` → `{items: [{id, snippet, sourceRef, sensitivity, memoryTier?}]}`. Read-only and consent-scoped. `memoryTiers` (episodic, semantic, procedural; never working) restricts the search (ADR-0021). `requestId` names the model request the search serves; Butler uses it only to join the Supervisor's shape-only observation to that turn. |
| (profile) `supervise.reflect` | host → runtime | Standard tier, prompt `supervise-v1`. Sent by Butler.app on the Supervisor's behalf (`host.model.generate`); the runtime never adds product-memory context to `supervise.*` calls. |
| `host.tool.propose` | runtime → host | `{toolCallId, name, arguments, requestId?}` → `{status, output}`. Goes through the Swift `ToolRegistry` gate. `requestId` as for `host.memory.search`. |

## Supervision fields (ADR-0021, ADR-0022)

Defined in `shared/schemas/runtime/Supervision.schema.json`. All are optional on the wire, so older peers keep working.

| Where | Field | Meaning |
|---|---|---|
| `ModelRequest.metadata` | `supervision` | `none`, `reflect` (default) or `card` |
| `ModelResponse` | `card` | `ReasoningCard`: basis by source index and memory tier, up to 3 assumptions, confidence, up to 3 open questions, optional next step. Content: shown to the person, never stored in telemetry or sent to the Supervisor |
| `ModelResponse` | `reflection` | `TurnReflection`: enums, integers and booleans only. Swift rejects unknown keys so free text cannot slip through |
| `ModelResponse` | `bundleVersion` | sha256 of the behaviour bundle the call ran under: the one given with `--bundle`, or the built-in default's (`butler_runtime.runtime.behaviour.default_bundle`). Always present from S6. |
| `SourceRef`, memory items | `memoryTier` | episodic, semantic or procedural, labelled by the host |
| `memory.note.propose` arguments | `LessonProposal` | `{kind, text ≤500, sourceRefs ≤5}`. The person approves before anything is stored |

The Supervisor's own stdio protocol is a separate contract: `shared/schemas/supervisor/SupervisorProtocol.schema.json`, generated from `butler_supervisor.api.protocol`.

## Deadlines and cancellation

- `deadlineMs` is relative to receipt. When it expires, the runtime cancels the work and replies with `timeout`. The host also enforces its own deadline, so a hung runtime can't hold the UI.
- Cancellation is cooperative: `runtime.cancel` cancels the asyncio task for `targetId`. Events that arrive after a cancel are dropped by the host's generation check.

## Errors

`RuntimeError.code` is one of: `invalid_request`, `unsupported_version`, `provider_auth`, `provider_rate_limited`, `provider_unavailable`, `timeout`, `cancelled`, `schema_violation`, `policy_denied`, `internal`. Messages are plain language and never include prompts, completions, or secrets. Only `provider_rate_limited` and `provider_unavailable` are `retryable`.

## Versioning

`protocolVersion` changes only for breaking changes. Additive optional fields don't change it. The hello handshake negotiates the highest version both sides support.

## Behaviour bundles (`--bundle`, Supervisor S6, ADR-0022)

`python -m butler_runtime --bundle <file>` runs a behaviour bundle approved in Butler.app. The file must be canonical JSON (sorted keys, no whitespace, UTF-8); its SHA-256 is its version. It sets profiles and tiers (the tier table applies to cloud providers only; the fake provider keeps its offline tiers), the retrieval plan, pinned prompt versions (only versions shipped with the runtime) and default supervision levels per family. A request's own `supervision` always wins. `--bundle` and `--profiles` cannot be combined. An invalid bundle stops the runtime at startup (exit 2) rather than running something unapproved.
