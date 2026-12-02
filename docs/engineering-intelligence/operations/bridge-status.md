---
title: macOS ⇄ Chrome bridge — current state and gaps
scope: core/macos (BridgeServerActor, butler-bridge-host) · core/chrome/workflow-mirror (BridgeClient, controller)
---

# macOS ⇄ Chrome bridge: current state and gaps

Butler for Mac owns planning, memory, and consent. The Chrome extension observes pages and mirrors settings. The two talk over **butler-bridge**. This doc records what works today and what is missing before the bridge can carry the two-step *reveal → decide* contract end to end.

> Originally reviewed against `feat/brand-logo` @ `222a80e`. File references are relative to the repo root. The protocol itself is specified in [`shared/bridge/README.md`](../../../shared/bridge/README.md).

## Status as of 2 December 2026

| Gap below | Status |
|---|---|
| 1. Setup and identity | **Open.** No pinned extension `key`; manifest install is still a paste in Mac Settings → Connect Chrome. |
| 2. The Mac can't push | **Closed for consent.** `BridgeServerActor` keeps a client registry, writes through the actor, and broadcasts `consent_update` when the user changes Butler or learning on the Mac. `candidate_clear` and generation broadcasts are still open. |
| 3. Chrome ignores most of the protocol | **Open.** Chrome now also handles `workflow_ack`, but not `candidate_*` or `action_result`. |
| 4. Context signal vs candidate rule | **Open.** |
| 5. Payload contracts are untyped | **Closed for sync and consent.** `hello_ack`, `consent_update`, `activity_sync`, `workflow_saved` and `workflow_ack` have JSON Schemas in `shared/bridge/payloads/`, strict Zod and strict Swift decoders, and shared conformance fixtures. `context_event`, `candidate_*`, `preview_decision`, `execute_action` and `action_result` are still untyped. |
| 6. Robustness | **Partly addressed.** Writes are serialised per connection through the actor. The semaphore read loop, silent read stop, version negotiation and `inReplyTo` are open. |
| 7. Testing | **Partly addressed.** `swift test` compiles again; `BridgeSyncTests` and `BridgeConformanceTests` cover the new messages. No socket-level or cross-process test yet. |

New since the review: Chrome sends `activity_sync` (revisioned, in-memory on the Mac) and `workflow_saved` (an outbox resent until acknowledged). See [ADR 0002](../adr/0002-bridge-sync-protocol.md).

The sections below are the original review, kept for the open items.

## How it's wired today

```
Chrome extension (service worker)
  BridgeClient ── connectNative("com.metacogna.butler.bridge")
        │  Native Messaging stdio: 4-byte LE length + JSON, max 1 MiB
        ▼
butler-bridge-host  (Butler.app/Contents/Helpers, started by Chrome per connection)
        │  relays frames unchanged
        ▼
~/Library/Application Support/Butler/bridge.sock  (AF_UNIX, 0600, same-UID peers only)
        ▼
BridgeServerActor (inside Butler.app) → Controller / ConsentStore / UI events
```

| Piece | Where | Status |
|---|---|---|
| Envelope schema | `shared/bridge/envelope.schema.json` | ✅ Defined; Zod mirror (`src/contracts/bridge.ts`) and Swift `BridgeEnvelope` agree on fields and `snake_case` type names. |
| Extension client | `core/chrome/workflow-mirror/src/background/bridge.ts` | ✅ Connects, sends `hello`, validates incoming frames, goes quietly offline, retries with backoff (1 s → 5 s → 15 s → 60 s → 5 min). |
| Native host shim | `core/macos/Sources/ButlerBridgeHost/main.swift` | ✅ Relays frames between stdio and the socket, caps frame size. |
| Socket server | `core/macos/Sources/ButlerMacHost/Bridge/BridgeServerActor.swift` | ✅ Binds the socket with mode 0600 and checks the peer's UID. Handles `hello`, `context_event`, `preview_decision`, `execute_action`, `consent_update`. |
| Host manifest install | `ButlerConsoleView` → **Install Bridge Manifest** | ⚠️ Manual: you paste the extension ID by hand. |
| Consent sync | Chrome `patch-settings` → `consent_update`; Mac `hello_ack` → Chrome settings | ⚠️ Works at connect time and from Chrome to Mac only (see gap 2). |

What actually works end to end today: Chrome connects, receives `hello_ack` carrying `enabled` / `learningEnabled` / `consentGeneration`, and applies it. Pausing Butler or turning learning off in Chrome reaches the Mac. With learning on, page transitions on granted sites reach the Mac as `context_event`.

## What's missing

Ordered by what blocks a usable pilot first.

### 1. Setup and identity (blocks every user)

| Gap | Detail | Fix |
|---|---|---|
| **No stable extension ID** | `wxt.config.ts` has no manifest `key`, so the unpacked ID comes from the folder path. Dev (`chrome-mv3-dev`) and prod (`chrome-mv3`) builds get different IDs. The PRD and task list 1.1 both call for a pinned dev `key`. | Generate a dev keypair. Put the public key in `manifest.key` and keep the private key out of git. Hard-code the resulting ID as the default `allowed_origins`. |
| **Manual manifest install** | The user copies the ID from `chrome://extensions` and pastes it into the Mac console. Task list 2.6 calls for an install on first run. | Write the manifest automatically when the app first runs (and on every launch, in case the app has moved). Use the pinned ID and keep the paste field only as an advanced override. |
| **Google Chrome only** | `installNativeMessagingManifest` writes only to `Google/Chrome/NativeMessagingHosts`. Chromium (used by Playwright), Canary, Edge, Brave, and Arc look in their own folders. | Write to every installed Chromium-family browser's folder, at minimum `Chromium/` so e2e can exercise the bridge. |
| **Manifest goes stale** | The manifest stores the absolute path of the helper inside whichever `Butler.app` installed it. Moving or rebuilding the app breaks the link silently. | Check and rewrite the manifest at launch if the path differs. |
| **Errors all look like "offline"** | Chrome can't tell "host not found" from "origin not allowed" from "Mac app not running". The popup shows the same offline copy for all three. When the Mac app isn't running, the shim also sends `{"protocolVersion":1,"status":"mac_host_unavailable"}`, which isn't a valid envelope, so the client drops it as malformed. | Give the client a `BridgeStatus` reason (`not_installed`, `not_allowed`, `mac_not_running`) taken from `lastError` and from a proper status frame, and show setup guidance in the popup. Make the shim's status frame a valid envelope (or a separate typed frame the schema allows). |

### 2. The Mac can't push (blocks the two-way contract)

`BridgeServerActor.runClientLoop` only ever **answers** a frame. It has no list of connected clients, so the Mac can't send anything on its own. As a result:

- **Pausing or changing learning on the Mac doesn't reach Chrome** until the next reconnect. The Mac UI emits nothing to the bridge, so a `consent_update` from the Mac is never sent. This breaks the rule that learning data is deleted as soon as consent is withdrawn: Chrome keeps learning locally until it reconnects.
- **Candidate expiry and invalidation** (2 min expiry, generation bumps) never produce a `candidate_clear` for Chrome.
- **Generation changes made on the Mac** never reach Chrome, so the generation Chrome stamps on its envelopes goes stale.

**Fix:** keep a registry of connected clients in the actor, with one write queue per connection. Broadcast `consent_update`, `candidate_clear`, and generation changes. Have the menu-bar pause/resume and the console's learning toggle call the broadcast.

### 3. Chrome ignores most of the protocol

`controller.handleEnvelope` handles only `hello_ack` and `consent_update`. Everything else is dropped:

| Message | Mac sends? | Chrome handles? | Missing |
|---|---|---|---|
| `candidate_offer` | ✅ in reply to `context_event` | ❌ | No state, badge, or popup UI for an offer (the `Butler · 1` cue, reason, Open / Dismiss). |
| `candidate_clear` | ✅ | ❌ | Clearing an offer that was shown. |
| `preview_decision` | n/a | ❌ never sent | Chrome has no way to Open / Dismiss / Cancel. |
| `execute_action` | n/a | ❌ never sent | Same as above. |
| `action_result` | ✅ | ❌ | Feedback, and the `butlerInitiated` stamp so Chrome doesn't learn from Butler's own actions. |

**Fix:** decide where the cue for a Chrome candidate lives. The Mac currently offers `openWorkflowConsole`, which acts on the Mac side, so Chrome may only need a badge plus Dismiss. Then add an offer state to the store, render it in the popup, and send `preview_decision`. Ignore any `candidate_*` frame whose `generation` is older than the current one.

### 4. Context signal and the candidate rule don't match

- Chrome sends `context_event` with `origin` + `normalizedPath`. It never sends `selectionText` or `noteText`.
- The Mac's candidate closure returns an offer only if there is captured text **or** the origin contains `notion.so`, `linear.app`, or `docs.google.com`. GitHub, ChatGPT, and Claude (three of the six presets) can never produce an offer, and the Notion/Linear/Docs offers fire on *every* transition.
- The rule is hard-coded inside `BridgeServerActor.handleEnvelope`, which mixes rule logic into the transport layer. The architecture guide keeps rules in `rules/*` and keeps the transport free of logic.

**Fix:** decide the Chrome-side signal (a transition to the usual next page, or an explicit selection captured with a user gesture). Move the rule into a ButlerCore rule that can be tested with an injected clock and store. Validate the `context_event` payload against a schema on both ends; today it's an untyped `Record<string, unknown>`.

### 5. Payload contracts are untyped

The envelope is checked against the schema, but `payload` is just `{ "type": "object" }`. Each side reads fields ad hoc (`payload["origin"]?.stringValue`, `MacConsentSchema`). A renamed field fails silently.

**Fix:** add a payload schema per message type to `shared/schemas/` (`HelloAck`, `ContextEvent`, `CandidateOffer`, `PreviewDecision`, `ActionResult`, `ConsentUpdate`). Mirror them in Zod and Swift, and reject unknown or missing fields on both ends.

### 6. Robustness

| Gap | Detail |
|---|---|
| Server reads stop silently | `while let incoming = try? readFrame(...)`: one bad frame (a decode failure) closes the connection with nothing logged. Log the error category (never the payload), skip the frame, and keep reading. |
| Blocking bridge to the actor | Each frame blocks a GCD thread on a `DispatchSemaphore` while an async `Task` runs. This works, but it's fragile under load and with Swift 6 strict concurrency (`nonisolated(unsafe)`). Prefer an `AsyncStream`-based read loop. |
| Host processes are short-lived | When the Mac app isn't running, the shim exits immediately and Chrome reconnects on the backoff schedule. That's acceptable, but each retry starts a process. Consider having the Mac app *trigger* a reconnect instead (for example, Chrome re-checks when the popup opens). |
| No protocol-version negotiation | Both sides hard-code `protocolVersion: 1`. The server silently drops other versions. Add a reply to `hello` for an unsupported version so the extension can show "update Butler". |
| `msgId` is never correlated | Replies don't reference the request's `msgId`, so Chrome can't match `candidate_offer` to the `context_event` that caused it. Add `inReplyTo`. |

### 7. Testing

- **No end-to-end bridge test.** Playwright loads Chromium, which doesn't read Chrome's host folder, and nothing starts the Mac side.
- **Missing pieces:**
  - a Swift test that drives `BridgeServerActor` over a temporary socket (round-trips `hello` → `hello_ack`, `context_event` → `candidate_offer`, rejecting a peer with a different UID);
  - a Vitest test of `BridgeClient` with a fake `connectNative` port (backoff, malformed frames, generation adoption);
  - an e2e test that installs a Chromium host manifest pointing at a fake host script and checks that the popup's sync line turns "connected".
- `swift test` currently fails to compile (`InMemoryStore` in `Tests/ButlerCoreTests/ButlerCoreTests.swift` lacks `purgeAllLocalHistory()`). Fix that first so bridge tests can run.

## Suggested order

1. Pinned extension `key`, plus manifest install on first run for Chrome and Chromium (unblocks setup and e2e, and gives dev and prod one ID).
2. Typed payload schemas, plus clear offline reasons in the popup.
3. Mac push channel with consent broadcast (closes the privacy gap).
4. Move the candidate rule into ButlerCore and settle the Chrome signal.
5. Handle offers and decisions in Chrome (`candidate_offer` / `clear` / `preview_decision` / `action_result`).
6. Bridge integration tests on both sides, then one Playwright test across the bridge.

Gen 3 items (running tasks, posting to GitHub or Linear, cloud inference, sync) stay out of scope. The only bridge action allowed is the Mac-side `openWorkflowConsole` / open-existing effect.
