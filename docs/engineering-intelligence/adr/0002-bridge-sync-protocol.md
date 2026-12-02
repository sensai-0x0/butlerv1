# ADR-0002: Mac pushes consent; Chrome syncs activity by revision and saved recordings by outbox

- **Status:** Proposed
- **Date:** 2026-12-02

## Context

The bridge was request/response only. The Mac could not tell Chrome that the user paused Butler or turned learning off, so Chrome kept learning until it reconnected, which broke the rule that revocation takes effect at once. Saved recordings stayed in `chrome.storage.local`. The Mac had no view of what Chrome was doing. Two branches addressed parts of this in parallel; this ADR records the combined result.

## Decision

1. **Push.** `BridgeServerActor` keeps a registry of connections and broadcasts `consent_update` (and candidate changes) whenever they change on the Mac (SUN-16).
2. **Saved recordings: `workflow_draft` with an outbox.** The Mac stores each draft and answers `workflow_draft_ack`: `accepted`, or `rejected` with `invalid_payload`, `paused` or `storage_failed` (from `develop`). Chrome keeps each recording queued until `accepted`, resends on every connect, and stops resending only after `invalid_payload` (`background/sync.ts`).
3. **Activity: `activity_sync`.** A debounced (400 ms) snapshot of runs and mode, with a `revision` that increases per Chrome session. The Mac keeps only newer revisions, resets on `hello`, and holds activity in memory. Runs are empty while paused.
4. **Revocation is symmetric.** Learning turned off on either side purges learned data on both: Chrome forgets on a pushed generation change; the Mac purges when Chrome's `consent_update` turns learning off (`syncConsentFromBridge`, tested by `ConsentPurgeTests`).

## Alternatives considered

- **Replicate every step to the Mac.** Exact, but ships far more behavioural data than the UI needs and makes the trail durable without learning consent.
- **Last-writer-wins on timestamps.** Clocks differ between processes; a per-session revision reset by `hello` is simpler and correct.
- **A second message pair for saved workflows** (`workflow_saved`/`workflow_ack`, built on this branch). Dropped in favour of `develop`'s `workflow_draft`, which already had typed rejection reasons.

## Consequences

- Revoking consent on the Mac reaches Chrome within one write; revoking it in Chrome purges the Mac.
- The Mac never persists activity; making it durable would need the learning consent (see [memory-model.md](../memory-model.md)).
- Tests: `BridgeSyncTests` and `BridgePushTests` (Swift), `sync.test.ts` and `bridge.test.ts` (Chrome), plus the shared fixtures.
