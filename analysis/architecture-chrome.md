---
title: "Architecture — Butler Chrome Extension (MV3)"
source_docs:
  - "../docs/processed/butler-inline-suggestions-without-breaking-flow-v2.md"
  - "../docs/processed/butler-ux-build-report-from-one-suggestion-to-a-production-system.md"
  - "../docs/processed/butler-architecture-guide.md"
  - "../docs/processed/butler-your-work-one-step-ahead.md"
note: "Applies the Butler architecture guide and web/browser UX research from docs/processed (Grammarly extension lessons, Superhuman Go/Inline Intelligence, CSS Custom Highlight API, WCAG 2.2) to a Chrome Manifest V3 extension."
---

# Architecture — Butler Chrome Extension (MV3)

## 1. Architectural Goal & Browser Constraints from `docs/processed`

The Chrome extension brings Butler's **notice -> inspect -> choose** contract into the browser without breaking user flow or degrading page performance. From [butler-inline-suggestions-without-breaking-flow-v2.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-inline-suggestions-without-breaking-flow-v2.md) and [butler-ux-build-report-from-one-suggestion-to-a-production-system.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-ux-build-report-from-one-suggestion-to-a-production-system.md), the Chrome architecture must honor five non-negotiable web engineering rules:

1. **Never inject persistent wrapper markup into page/editable DOM:** Grammarly's engineering write-ups showed that inserting wrapper nodes breaks host editors and keeping overlay geometry aligned causes input lag.
2. **Keep detection off the keystroke & composition path:** Evaluate only on meaningful transitions (navigation complete, explicit save/submit boundary, or deliberate user command), never during typing or IME composition.
3. **Passive cue != selection hijacking:** Never pop up menus automatically on text selection; `Butler: Inspect Selection` (if added later) must be an explicit command.
4. **No hover-only interactions & WCAG 2.2 compliance:** Owned UI controls must be keyboard-operable, meet `>= 24 x 24` CSS px target size (`WCAG 2.5.8`), and any hover/focus supplement must be dismissible, hoverable, and persistent (`WCAG 1.4.13`).
5. **MV3 Ephemeral Service Worker resilience:** Chrome MV3 terminates idle service workers; session state must survive or cleanly re-derive without losing generation safety or firing stale cues.

---

## 2. Manifest V3 Component Topology

```text
  Active Browser Tab (Web Page)                   Chrome Browser UI
  ┌────────────────────────────┐         ┌────────────────────────────────┐
  │ Content Script (Isolated)  │         │ Toolbar Action Badge (Butler·1)│
  │ - Transition/Anchor Reader │         │ + Popup / Side Panel Preview   │
  │ - CSS Custom Highlight API │         │   (Explicit Open / Dismiss)    │
  └─────────────┬──────────────┘         └───────────────┬────────────────┘
                │ chrome.runtime.Port / Message          │
                └──────────────────┬─────────────────────┘
                                   ▼
                ┌──────────────────────────────────────┐
                │   MV3 Service Worker (Background)    │
                │ - HostTabAdapter & Context Snapshot  │
                │ - Local State Machine / Suppression  │
                │ - ChromeActionRunner (bounded)       │
                │ - BridgeClient (connectNative port)  │
                └──────────────────┬───────────────────┘
                                   │ stdio Native Messaging
                                   ▼
                        butler-bridge -> macOS App
```

---

## 3. Component Responsibilities

### A. MV3 Service Worker (`background/`)
Mirrors `host/events.ts` + `core/controller.ts` + `host/actionRunner.ts`:
- **`TabContextAdapter`:** Listens to `chrome.tabs.onActivated`, `chrome.webNavigation.onCompleted`, and bounded page-state signals from content scripts. Emits normalized `BrowserSnapshot` values (`tabId`, `windowId`, `origin`, `normalizedPath`, `domVersion`, `generation`, `capturedAtMs`)—never raw page bodies or form values.
- **`SessionController`:** Tracks at most one active `Candidate` per active tab/context, enforces the **750 ms evaluation deadline** and **2-minute expiry**, and holds an in-memory per-`(tabId, origin+path, domVersion)` dismissal map.
- **`BridgeClient`:** Maintains the `chrome.runtime.connectNative("com.metacogna.butler.bridge")` port to `butler-bridge` (with bounded backoff if the macOS app is not running, falling back silently to local-only/idle rather than throwing toast errors).
- **`ChromeActionRunner`:** The *only* module permitted to execute browser-side effects after revalidating `generation`, active tab identity, and destination allowlists:
  - MVP / Read-only effects: focus an existing tab (`chrome.tabs.update`), open a validated workspace/tool URL (`chrome.tabs.create`), or scroll/reveal an anchor.
  - Future Gen 3 effects (explicit approval only): populate an explicit draft field without ever clicking Submit/Post/Merge.

### B. Content Script (`content/`) — Minimal & Non-Invasive
- **Zero-markup rule:** Strictly runs in Chrome's isolated world (`ISOLATED`). Never modifies the host page's DOM tree to wrap text.
- **Cue & Anchor Rendering (when an anchor belongs to a specific span):**
  - Uses the native **`CSS.highlights` (CSS Custom Highlight API)** + `Range` objects for non-intrusive dotted underlines (`::highlight(butler-context)`) paired with a separate, accessible **Context / Evidence** trigger—not clickable text wrappers.
  - Stores anchors using **W3C Web Annotation Data Model** principles: `domVersion`, quoted span, and local prefix/suffix context. If re-anchoring is ambiguous after page mutation, **fail closed** and remove the highlight rather than pointing to the wrong phrase.
- **Performance guard:** Uses `MutationObserver` only with debounced idle scheduling (`requestIdleCallback`) when a candidate is already active for invalidation checks—never synchronously inside `input`/`keydown`/`compositionupdate`.

### C. UI Surfaces (`ui/`) — Toolbar Badge, Popup & Optional Side Panel
- **Primary Passive Cue (`chrome.action`):**
  - Shows a quiet badge (`1`) and accessible title (`"Butler: 1 suggestion for this page"`) when a valid candidate exists for the active tab; clears immediately on tab switch, edit/navigation invalidation, or expiry.
  - Zero floating overlays injected onto third-party sites by default.
- **Primary Preview Surface (Extension Popup / Command Shortcut):**
  - Triggered by clicking the toolbar icon or pressing the extension shortcut (equivalent to `butler.showSuggestion`).
  - Displays **one action**, **one destination**, and **one verifiable reason** (e.g., `"Matches local branch checkout/totals · opened in VS Code"` or `"After reviewing this PR, you opened docs/release-checklist.md in 3 of 4 recent sessions"`).
  - Explicit buttons: `Open ...` (`Enter`), `Dismiss suggestion` (`↓` + `Enter`), and `Esc` (closes popup cleanly without dismissing or teaching negative feedback).
- **Future Companion Surface (`chrome.sidePanel`):**
  - Reserved for `[PROD]` multi-candidate review queues or Gen 3 multi-step handoff previews where users inspect steps, destinations, data leaving the machine, and irreversible actions before approval.

---

## 4. Permissions & Security Model

- **Least-privilege Manifest (`manifest.json`):**
  - Required at baseline: `"activeTab"`, `"storage"`, `"nativeMessaging"`.
  - Optional/user-granted host permissions (`optional_host_permissions`) for specific developer tools (e.g., GitHub, Linear/Jira, localhost) rather than `<all_urls>` at install time.
- **Strict Origin & Content Isolation:**
  - Page URLs/paths are normalized in the Service Worker and checked against user-enabled domains before sending context snapshots across `butler-bridge`.
  - Never read password inputs, `.env`/secret views, incognito tabs (unless explicitly permitted by user in Chrome settings, and even then learning stays disabled by default), or clipboard contents.
  - Disabling Butler (`butler.enabled = false`) or learning in either Chrome or macOS immediately clears badges, aborts in-flight bridge evaluations, and purges local state.
