# Architecture

Butler is two local apps and an offline training pipeline. Butler for Mac is the brain: it owns consent, memory, planning and every effect. The Chrome extension is a thin observer with a small UI. Nothing runs in the cloud; the only optional network call is an LLM request the user enables with their own key.

```
┌──────────────────────────── Chrome (MV3) ─────────────────────────────┐
│ content script (granted sites only)   service worker                  │
│  presence cursor, click kind ───────►  WindowTracker → Store (Zustand)│
│                                        runs + recognizer (bundled JSON)│
│ popup (React, Zustand) ◄── port ────── Controller ── MacSync ─┐        │
└───────────────────────────────────────────────────────────────┼────────┘
                                   Native Messaging (stdio)     │
                                   butler-bridge-host ◄─────────┘
                                   bridge.sock (0600, same UID)
┌──────────────────────────── Butler for Mac ───────────────────┼────────┐
│ BridgeServerActor ── Controller (state machine, generations) ─┘        │
│        │                 ToolRegistry (6-step gate) ── ActionRunner     │
│        ▼                 WorkflowPlanner (DAG)       SafeValidator      │
│ ButlerConsoleViewModel ── EncryptedStore (GRDB, AES-GCM) ── Keychain    │
│ ButlerConsoleView studio, Connectors: notes folder, Projects DB, LLM   │
│ ButlerPanelView (assist), Routines, Accessibility reader               │
└────────────────────────────────────────────────────────────────────────┘
          ▲ models (JSON)
┌─────────┴── mlOps (offline) ──────────────────────────────────────────┐
│ data audit → recognizer (naive Bayes) → next-step (Markov) → export    │
└────────────────────────────────────────────────────────────────────────┘
```

## Components and boundaries

| Component | Path | Owns | Must not |
|---|---|---|---|
| Content script | `core/chrome/.../src/content/` | Presence cursor; kind of control clicked while building | Read text, keys, selection; inject wrappers into editable content |
| Service worker | `src/background/` | Trail, runs, recording, drafts outbox, badge | Plan, call models over the network, store credentials |
| Core (pure) | `src/core/` | Path anonymisation, presence reducer, run segmentation, recognizer runtime, settings rules | Touch `chrome.*` or the DOM |
| Popup | `src/popup/` | Rendering and requests; local UI state in Zustand | Hold truth; it mirrors the background |
| Bridge host | `core/macos/Sources/ButlerBridgeHost/` | Relaying frames | Interpret them |
| `ButlerCore` | `core/macos/Sources/ButlerCore/` | Contracts, state machine, tool registry and gate, DAG planner, bridge payload types | Import AppKit, SwiftUI or SQLite |
| `ButlerMacHost` | `core/macos/Sources/ButlerMacHost/` | Bridge server, encrypted store, Keychain, connectors, safe validation, UI | Bypass the gate for any tool call |
| mlOps | `mlOps/butler_ml/` | Data validation, audit, training, export, report | Ship a model without a parity fixture |

## How data moves

1. **A tab changes.** `WindowTracker` turns it into a `Step`: site name plus a structural path (`/:owner/:repo/pull/:id`), or "Another site" for anything not granted. Incognito is skipped.
2. **The store reduces it.** `reducePresence` appends to the trail (max 60), to the recording while building, and to habit counts only while learning is on. Steps Butler caused are ignored.
3. **Runs are derived, not stored.** On every view, `describeRuns` splits the trail at pauses over 10 minutes and asks the recognizer to name each run. It names one only when at least two distinct sites are present and confidence ≥ 0.85; otherwise "Not a workflow yet".
4. **The popup and the Mac see the same picture.** The popup gets a Zod-validated `PresenceView` over a port. `MacSync` sends the Mac a debounced `activity_sync`.
5. **Saving a recording** creates a draft, sends `workflow_draft`, and keeps it in the outbox until `workflow_draft_ack` says `accepted`. The Mac stores it with the Chrome drafts in the routine library.
6. **A meeting note becomes a project update** only through the review flow: plan → read steps through the gate → extraction with source lines → `describe_schema` → field diff → user approval → idempotent write with a rollback snapshot.

## Invariants that span components

- **Recommender proposes; action runner disposes.** Models, rules and LLMs produce proposals. Only the action runner performs effects, after the gate.
- **One candidate at a time,** scoped by generation. Stale async work may finish but cannot render or act.
- **Core is platform-free** on both sides (`src/core/`, `ButlerCore`), with injected clock and storage so it is deterministic in tests.
- **One design system.** `shared/design/tokens.json` generates the CSS, TypeScript and Swift themes; lint fails if they are stale. See [ADR 0001](adr/0001-shared-design-tokens.md).
- **One protocol.** `shared/bridge/` is the contract; both sides are tested against the same fixtures. See [ADR 0002](adr/0002-bridge-sync-protocol.md).
