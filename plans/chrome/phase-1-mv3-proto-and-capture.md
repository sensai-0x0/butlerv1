---
title: "Chrome Phase 1 ([PROTO]) — Thin MV3 Shell, Badge/Popup & Explicit Capture"
phase: 1
milestone_ref: "M3 ([PROTO])"
---

# Chrome Phase 1 (`[PROTO]`): MV3 Shell & Explicit Capture Loop

**Goal:** Prove the **notice -> inspect -> choose** interaction loop and explicit user-invoked capture in a clean Manifest V3 extension against a local fixture page—before adding Side Panel complexity or broad connectors.

---

## 1. Minimal Manifest V3 Scaffold (`plans/AGENT-PROMPT.md`, `06-permissions-and-safety.md`)
- Create `manifest.json` (MV3) with **only**:
  ```json
  {
    "manifest_version": 3,
    "permissions": [
      "activeTab",
      "scripting",
      "sidePanel",
      "contextMenus",
      "storage",
      "nativeMessaging"
    ]
  }
  ```
- Register:
  - Toolbar action (`"Start workflow"`).
  - Context-menu item (`"Turn selection into workflow"`).
  - Command shortcut (`_execute_action` / toggle capture/side panel).

## 2. Service Worker Core & State Machine (`analysis/architecture-chrome.md`, `analysis/01-extension-steps.md`)
- Implement `TabContextAdapter` + `SessionController` in `background/`:
  - Track active tab `BrowserSnapshot` (`tabId`, `windowId`, `origin`, `normalizedPath`, `domVersion`, `generation`, `capturedAtMs`).
  - Enforce monotonic `generation` invalidation, **750 ms evaluation deadline**, **2-minute expiry**, and in-memory per-`(tabId, origin+path, domVersion)` dismissal tracking.
- Enforce **explicit-only capture** (`web.capture_selection`, `web.read_page_context`):
  - Only read selected text, page title, URL, or visible text **after explicit user invocation** (toolbar click, context menu, or shortcut)—never passively on tab load or typing.

## 3. Quiet Badge & `Esc`-Safe Popup (`analysis/01-extension-steps.md`)
- Use `chrome.action` badge (`1`, accessible title `"Butler: 1 suggestion for this page"`) as the passive cue—hidden at `0`, zero floating overlays injected onto web pages.
- Build the minimal Toolbar Popup (`ui/popup.*`) matching the Quick Pick contract:
  - Displays **one action**, **one destination**, and **one checkable reason** (or `"No suggestion for this page"`).
  - Explicit buttons: `Open ...` (`Enter`), `Dismiss suggestion` (`↓` + `Enter`).
  - `Escape` closes the popup without dismissing or teaching negative feedback.

## 4. Isolated Fixture & 7-Case Smoke Test (`analysis/01-extension-steps.md`)
- Test against a local static fixture containing the `Client call — December 1` note before touching live SaaS sites:
  1. Typing/scrolling on page -> zero badge/popup changes.
  2. Explicit capture/match -> badge `1` appears without stealing focus.
  3. `Escape` in popup -> closes cleanly, badge remains.
  4. Explicit accept -> runs only the single displayed read/open action.
  5. `Dismiss suggestion` -> clears badge; re-evaluating same unchanged version does not re-show.
  6. Navigation/tab switch -> invalidates cue immediately without error toast.
  7. Unsupported/unmatched page -> no proactive badge; toolbar command still responds cleanly.

## Exit Criteria
- [ ] MV3 extension loads cleanly with zero forbidden permissions (`tabs`, `cookies`, `webRequest`, `clipboardRead`, broad `host_permissions`).
- [ ] All 7 keyboard/focus smoke tests pass on an isolated local fixture.
- [ ] Zero passive page reads or DOM mutations occur prior to explicit user invocation.
