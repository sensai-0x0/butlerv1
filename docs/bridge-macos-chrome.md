---
title: macOS ⇄ Chrome bridge — current state and gaps
scope: core/macos (BridgeServerActor, butler-bridge-host) · core/chrome/workflow-mirror (BridgeClient, controller)
---

# macOS ⇄ Chrome bridge: current state and gaps

Butler for Mac owns planning, memory, and consent. The Chrome extension observes pages and mirrors settings. The two talk over **butler-bridge**. This doc records what works today and what is missing before the bridge can carry the two-step *reveal → decide* contract end to end.

> Reviewed against `feat/brand-logo` @ `222a80e`. File references are relative to the repo root.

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
| Envelope schema | `shared/schemas/BridgeEnvelope.schema.json` | ✅ Defined; Zod mirror (`src/contracts/bridge.ts`) and Swift `BridgeEnvelope` agree on fields and `snake_case` type names. |
| Extension client | `core/chrome/workflow-mirror/src/background/bridge.ts` | ✅ Connects, sends `hello`, validates incoming frames, goes quietly offline, retries with backoff (1 s → 5 s → 15 s → 60 s → 5 min). |
| Native host shim | `core/macos/Sources/ButlerBridgeHost/main.swift` | ✅ Relays frames between stdio and the socket, caps frame size. |
| Socket server | `core/macos/Sources/ButlerMacHost/Bridge/BridgeServerActor.swift` | ✅ Binds the socket with mode 0600 and checks the peer's UID. Handles `hello`, `context_event`, `preview_decision`, `execute_action`, `consent_update`. |
| Host manifest install | `ButlerConsoleView` → **Install Bridge Manifest** | ⚠️ Manual: you paste the extension ID by hand. |
| Consent sync | Chrome `patch-settings` → `consent_update`; Mac `hello_ack` → Chrome settings | ⚠️ Works at connect time and from Chrome to Mac only (see gap 2). |

What actually works end to end today: Chrome connects, receives `hello_ack` carrying `enabled` / `learningEnabled` / `consentGeneration`, and applies it. Pausing Butler or turning learning off in Chrome reaches the Mac. With learning on, page transitions on granted sites reach the Mac as `context_event`.

## What's missing

Ordered by what blocks a usable pilot first.

### 1. Setup and identity: ✅ fixed in `feat/sun-14-bridge-setup` (SUN-14)

| Was | Now |
|---|---|
| No stable extension ID; dev and prod builds differed. | Manifest `key` pins `copcmgjiilhjekhdfafomgmflmjddaoj`. The public key and ID live in `shared/bridge/identity.json`; Swift (`BridgeIdentity`) and TypeScript (`src/contracts/identity.ts`) are tested against it. |
| Manual paste of the ID into the Mac console. | `NativeMessagingInstaller` writes or repairs the manifest on every launch. The paste field is now an advanced "extra ID" override. |
| Google Chrome only. | Every installed Chromium-family browser: Chrome (Beta, Canary), Chromium, Edge, Brave, Vivaldi. Chrome for Testing is skipped on purpose (Playwright owns it). Arc is not covered yet. |
| Manifest went stale when the app moved. | Each launch compares and rewrites; an already-correct file is left untouched. |
| Every failure looked like "offline"; the shim's status frame was rejected as malformed. | The shim sends a schema-valid `host_status` envelope. The client reports `not_installed`, `not_allowed`, `mac_not_running`, or `unknown`, and the popup shows a next step for each. |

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

1. ~~Pinned extension `key`, plus manifest install on first run for Chrome and Chromium.~~ Done (SUN-14).
2. Typed payload schemas, plus clear offline reasons in the popup.
3. Mac push channel with consent broadcast (closes the privacy gap).
4. Move the candidate rule into ButlerCore and settle the Chrome signal.
5. Handle offers and decisions in Chrome (`candidate_offer` / `clear` / `preview_decision` / `action_result`).
6. Bridge integration tests on both sides, then one Playwright test across the bridge.

Gen 3 items (running tasks, posting to GitHub or Linear, cloud inference, sync) stay out of scope. The only bridge action allowed is the Mac-side `openWorkflowConsole` / open-existing effect.
