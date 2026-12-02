# 0002. Mac pushes consent; Chrome syncs activity by revision and saved workflows by outbox

- **Status:** Accepted
- **Date:** 2026-12-02

## Context

The bridge was request/response only. The Mac could not tell Chrome that the user paused Butler or turned learning off, so Chrome kept learning until it next reconnected, which broke the rule that revocation takes effect at once. Saved workflows stayed in `chrome.storage.local` and never reached the Mac, which is meant to own the library. The Mac had no view of what Chrome was doing.

## Decision

1. `BridgeServerActor` keeps a registry of connected clients and routes every write through the actor. It broadcasts `consent_update` whenever consent changes on the Mac.
2. Chrome sends `activity_sync`: a debounced (400 ms) snapshot with a `revision` that increases per Chrome session. The Mac keeps only newer revisions, resets on `hello`, and holds activity in memory.
3. Chrome sends `workflow_saved` for each recorded workflow and keeps it in an outbox (`syncedAtMs: null`) until `workflow_ack` says `saved`. Unsynced drafts are resent on every connect. The Mac stores each as `wf_chrome_<draftId>`, an idempotent upsert.

## Alternatives considered

- **Event log replication of every step.** Exact, but it ships far more behavioural data to the Mac than the UI needs, and would make the trail durable without learning consent.
- **Last-writer-wins on timestamps.** Clocks differ between processes; a per-session revision with reset on `hello` is simpler and correct.
- **Delete drafts from Chrome once sent.** Loses work if the Mac crashes before storing; the acknowledgement makes delivery at-least-once and storage makes it idempotent.

## Consequences

- Revoking consent on the Mac reaches Chrome within one write.
- The Mac never persists activity; making it durable would need the learning consent (see [memory-model.md](../memory-model.md)).
- Tests: `BridgeSyncTests` (revisions, reset, idempotent saves, rejection) and `sync.test.ts` (payload builders, paused sends no runs).
