# 0003. `shared/bridge/` is the protocol source of truth, with closed schemas and shared fixtures

- **Status:** Accepted
- **Date:** 2026-12-02

## Context

The envelope schema lived among domain entities in `shared/schemas/`, and `payload` was an open object. Each side read fields ad hoc. When payload types were added, three definitions existed (JSON Schema, Zod, Swift `Codable`) with no test that they agreed. Writing a conformance test immediately found two disagreements: Zod silently *stripped* an unknown field from runs and consent instead of rejecting it, and Swift's `Codable` silently ignored unknown keys. A payload carrying a URL would have been accepted.

## Decision

- The protocol lives in `shared/bridge/`: `envelope.schema.json`, `messages.json` (the catalogue), `payloads/*.schema.json`, and `fixtures/{valid,invalid}/`.
- Every payload schema is closed. Zod uses `.strict()`; Swift types conform to `StrictBridgePayload`, which rejects unknown keys at every object path before decoding.
- Both apps run the same fixtures: `bridge.conformance.test.ts` (Ajv for JSON Schema, plus Zod) and `BridgeConformanceTests.swift`. Both check that their message-type enum equals the catalogue.
- `check_contracts.py` scans `shared/bridge/` and verifies every catalogued payload file exists.

## Alternatives considered

- **Generate Zod and Swift from JSON Schema.** Removes duplication, but generated Swift `Codable` is awkward, and validation rules such as trimming need hand code anyway. Shared fixtures catch drift without a code generator.
- **Protocol Buffers.** Strong typing and versioning, but a toolchain on both sides for a dozen local messages, and harder to read in a log.

## Consequences

- Adding a message means a schema, fixtures, a Zod schema and a Swift type; the README lists the steps. The conformance tests fail until all four agree.
- Privacy rules become testable data: `activity-sync-url-smuggled.json` and `workflow-saved-keystroke-step.json` must be rejected by every implementation.
- Six legacy messages are still untyped and are listed as such in the catalogue.
