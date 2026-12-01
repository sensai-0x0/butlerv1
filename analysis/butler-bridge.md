---
title: "Architecture — butler-bridge (Connecting macOS & Chrome)"
source_docs:
  - "../docs/processed/butler-architecture-guide.md"
  - "../docs/processed/butler-your-work-one-step-ahead.md"
  - "../docs/processed/butler-ux-build-report-from-one-suggestion-to-a-production-system.md"
note: "Defines the local IPC bridge connecting the Chrome MV3 extension and the Butler macOS host while preserving docs/processed contracts for latency, generation safety, consent isolation, and bounded authority."
---

# Architecture — `butler-bridge`

## 1. Purpose & Role in Butler's Product Arc

In `docs/processed`, Generation 1 and Generation 2 begin inside one tool (VS Code), while **Generation 3** (*"I didn't have to carry that between tools"*)—and cross-surface Gen 2 habits spanning IDE/files and browser tabs—require tools to share **lightweight workflow state** without exposing raw user content or granting ambient cross-app control.

`butler-bridge` is the **local-only, authenticated IPC layer** linking the **Chrome MV3 Extension** (and optionally a VS Code extension) to the **Butler macOS Application**.

---

## 2. Transport Architecture (Why Native Messaging + Unix Socket)

Chrome MV3 extensions cannot open raw Unix domain sockets directly, and running an unauthenticated `localhost` HTTP/WebSocket server introduces local port-hijacking, CORS, and CSRF risks from arbitrary browser tabs or local processes.

Therefore, `butler-bridge` uses a **two-hop local transport**:

```text
┌────────────────────────┐
│ Chrome MV3             │
│ Service Worker         │
└───────────┬────────────┘
            │ chrome.runtime.connectNative("com.metacogna.butler.bridge")
            │ (4-byte LE uint32 length-prefixed JSON over stdin/stdout)
            ▼
┌────────────────────────┐
│ butler-bridge-host     │  (Lightweight CLI shim inside Butler.app/Contents/Helpers/)
│ (Spawned by Chrome)    │
└───────────┬────────────┘
            │ Local Unix Domain Socket (0600, same UID)
            │ ~/Library/Application Support/Butler/bridge.sock
            ▼
┌────────────────────────┐
│ Butler macOS App       │
│ (BridgeServerActor)    │
└────────────────────────┘
```

### Why a Shim + Unix Socket?
- **Chrome spawns a new process per `connectNative` call:** Chrome expects a stdio binary, not a running GUI app. Having `butler-bridge-host` connect to `bridge.sock` keeps the long-lived `Controller`, in-memory suppression state, and serialized `LearningStore` inside the single macOS app instance.
- **OS-enforced authentication:**
  1. Chrome only launches the host if the requesting extension ID matches `allowed_origins` in `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.metacogna.butler.bridge.json`.
  2. `bridge.sock` is created with `0600` file permissions inside a `0700` user directory and verifies peer UID (`LOCAL_PEERCRED` / `getpeereid`) equals the current user before accepting messages.
  3. Zero TCP ports are opened on `127.0.0.1` or `0.0.0.0`.

---

## 3. Protocol & Typed Message Contracts

All frames use a typed JSON envelope extending the contracts in [butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md):

```ts
type BridgeEnvelope<TType extends string, TPayload> = {
  protocolVersion: 1;
  msgId: string;
  sourceClient: 'chrome' | 'vscode' | 'macos';
  generation: number; // Monotonic context token; stale replies are dropped
  sentAtMs: number;
  type: TType;
  payload: TPayload;
};
```

### Core Message Types

1. **`hello` / `hello_ack` (Handshake & Policy Sync):**
   - Exchanged on connect. `BridgeServerActor` immediately returns `{ enabled: boolean, learningEnabled: boolean, consentGeneration: number }`.
   - If `enabled === false`, Chrome goes idle immediately. If `consentGeneration` incremented, Chrome drops any cached state.
2. **`context_event` (Chrome -> macOS):**
   - Sent only on eligible transitions (tab focus / navigation complete / explicit trigger)—never on keystrokes.
   - Payload mirrors `SourceSnapshot`: `{ rootKey, contextKey, origin, path, domVersion, isFocused }` (never page HTML, body text, or form input values).
3. **`candidate_offer` / `candidate_clear` (macOS -> Chrome):**
   - Sent within the **750 ms evaluation deadline** (targeting `< 250 ms` p95 end-to-end).
   - Payload mirrors `Candidate`: `{ id, sourceGeneration, targetSummary, targetKind, targetRef, evidence, expiresAtMs, allowedAction }`.
   - `candidate_clear` invalidates stale Chrome badges immediately when context shifts in macOS/IDE.
4. **`preview_decision` (Chrome -> macOS):**
   - Sent when user acts in the Chrome popup: `{ candidateId, generation, choice: 'open' | 'dismiss' | 'cancel' }`.
   - `cancel` (`Esc`) leaves candidate active; `dismiss` records version-scoped suppression; `open` triggers revalidation.
5. **`execute_action` / `action_result` (macOS <-> Chrome):**
   - If the target lives on macOS/IDE (e.g., *"Open `tests/checkout/totals.test.ts`"* or *"Focus VS Code"*), macOS `ActionRunner` validates and executes it locally.
   - If the target lives in Chrome (e.g., *"Open/focus PR tab"*), macOS `ActionRunner` validates the allowlisted URL/tab ID and sends `execute_action` back to Chrome's `ChromeActionRunner`, which revalidates tab/window focus before executing and returns `OpenResult` (`'opened' | 'stale-context' | 'missing-target' | 'rejected-target' | 'open-failed'`).
6. **`consent_update` (Bidirectional Control Sync):**
   - Propagates `butler.enabled` kill switch or learning opt-out across both runtimes immediately.

---

## 4. Latency, Lifecycle & Failure Handling

- **Latency budget alignment (`docs/processed`):**
  - Native Messaging + Unix domain socket round-trip on macOS is sub-millisecond to a few milliseconds, leaving virtually the entire **`250 ms` p95 cue budget** and **`150 ms` p95 preview budget** for rule lookup and UI rendering.
  - Pre-publish `Candidate` to Chrome as soon as evaluation completes so clicking the Chrome badge opens the popup locally in `< 150 ms` without waiting on a synchronous bridge round-trip.
- **MV3 Service Worker wake/sleep resilience:**
  - When Chrome suspends the Service Worker, the `connectNative` port closes cleanly, causing `butler-bridge-host` to exit cleanly (zero orphan processes).
  - On wake, Chrome reconnects and fetches current `hello_ack` policy state; stale pre-sleep `generation` tokens are automatically discarded.
- **macOS App Offline / Unavailable:**
  - If `bridge.sock` is absent or refuses connection, `butler-bridge-host` exits with a clean structured status (`mac_host_unavailable`). Chrome transitions silently to `idle` and shows no unsolicited error toast (only showing `"Butler desktop companion is not running"` if the user explicitly clicks the extension icon).

---

## 5. Security & Trust Invariants Across the Bridge

1. **No ambient execution:** `butler-bridge` never accepts shell commands, arbitrary file paths, or raw scripts. Every `execute_action` maps to a closed enum of pre-registered action kinds (`open-existing-file`, `focus-tab`, `open-allowlisted-url`, and—in future Gen 3—explicitly approved `stage-draft` that never auto-submits).
2. **TOCTOU & Stale-Generation Protection:** Both ends check `generation` and `expiresAtMs` before publishing UI and again *before and after* any async filesystem/tab check prior to execution.
3. **Zero Silent Cross-Root or Cross-Origin Leaks:** Chrome-originated context cannot ask macOS to read/open files outside user-registered workspace roots; macOS-originated actions cannot instruct Chrome to inject scripts or read arbitrary tabs.
4. **No Self-Training Loops:** Any tab switch or file open initiated via `execute_action` carries a `butlerInitiated: true` guard so neither Chrome nor macOS records the resulting focus event as a human transition sample.
5. **Path-Free Diagnostics:** Bridge logs record message types, latency buckets, and `OpenResult` codes only—never workspace paths, URLs, titles, or text snippets.
