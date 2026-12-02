# ADR-0005: Zod validates every boundary; Zustand holds extension state

- **Status:** Proposed
- **Date:** 2026-12-02

## Context

The background kept state in a hand-written store with its own listener set and persistence inline in each mutation. The popup cast messages from the background with `as PresenceView`, so a malformed message would render garbage. Both libraries were already dependencies but Zustand was unused.

## Decision

- **Zod at every boundary**, with no type casts on untrusted data: bridge envelopes and payloads (both directions), popup requests, the `PresenceView` the popup receives, content-script messages, stored settings, presence and drafts, and the bundled model file. Malformed input fails closed: defaults for storage, "names nothing" for the model, a clear message in the popup.
- **Zustand for state.** The background store is a `zustand/vanilla` store of immutable snapshots; persistence to `storage.local` and `storage.session` is a subscriber that diffs the previous and next snapshot. The popup uses a React Zustand store for the validated view plus local UI state (which screen is open). Pure reducers (`reducePresence`) stay framework-free.

## Alternatives considered

- **Keep the custom store.** It worked, but persistence was coupled to every mutation and there was no selector-based subscription for the UI.
- **Redux Toolkit.** More ceremony than a service worker with one state tree needs.
- **TanStack Query.** Suited to server caches, not a single long-lived port; removed as unused.

## Consequences

- Types are inferred from schemas, so the runtime check and the static type cannot disagree.
- Every new message or stored key needs a schema; reviews should reject casts of external data.
