# ADR-0003: `shared/bridge/` is the protocol source of truth, with closed schemas and shared fixtures

- **Status:** Proposed
- **Date:** 2026-12-02

## Context

The bridge envelope lived among domain entities in `shared/schemas/`, with `payload` as an open object, and each side read fields ad hoc. `develop` (SUN-15) then typed every payload in JSON Schema, Zod and Swift, with shared fixtures both apps load. A parallel effort on this branch found the same risk from the other direction: a payload carrying an unexpected field (for example a URL) was silently stripped by non-strict Zod and ignored by plain Swift `Codable` instead of being refused.

## Decision

- The protocol lives in `shared/bridge/`: `envelope.schema.json`, `payloads/<Type>.schema.json`, `fixtures/{valid,invalid,invalid-payload}/`, and `identity.json`. Domain entities stay in `shared/schemas/`.
- Every payload schema is closed. Zod uses `.strict()`; every Swift payload rejects unknown keys in `init(from:)` (`rejectUnknownKeys`).
- Both apps run the same fixtures (`bridge.test.ts`, `BridgeContractTests.swift`). Fixture counts are derived from the message-type list, so a new type without fixtures fails the build.
- `check_contracts.py` checks the envelope's `type` enum against the canonical contract and that every payload schema is closed; `validate_fixtures.py` checks fixtures against the JSON Schemas.

## Alternatives considered

- **Generate Zod and Swift from JSON Schema.** Removes duplication, but generated Swift `Codable` is awkward and refinements need hand code anyway. Shared fixtures catch drift without a generator.
- **Protocol Buffers.** Strong typing and versioning, but a toolchain on both sides for a dozen local messages, and harder to read in a log.

## Consequences

- Adding a message means a schema, four fixtures, a Zod schema and a Swift type; `shared/bridge/README.md` lists the steps, and the suites fail until all agree.
- Privacy rules become testable data: `activity_sync_extra_field.json` carries a smuggled URL that every implementation must reject.
