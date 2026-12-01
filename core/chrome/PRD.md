---
title: "Butler / Workflow Mirror — Chrome MV3 Extension MVP PRD"
status: "Draft (M0 Baseline)"
target_location: "core/chrome/"
sources:
  - "../../plans/GOALS.md"
  - "../../plans/ROADMAP.md"
  - "../../plans/MILESTONES.md"
  - "../../plans/STACK.md"
  - "../../plans/AGENT-PROMPT.md"
  - "../../plans/raw-project.md"
  - "../../plans/chrome/README.md"
  - "../../plans/workflow-mirror/06-permissions-and-safety.md"
  - "../../plans/workflow-mirror/07-chrome-extension-spec.md"
  - "../../analysis/01-extension-steps.md"
  - "../../analysis/architecture-chrome.md"
  - "../../analysis/butler-bridge.md"
---

# MVP Product Requirements Document (PRD): Butler Chrome Extension (MV3)

## 1. Executive Summary & Product Objective

The **Butler Chrome Extension** (`core/chrome/`) is a thin, least-privilege **capture-and-review surface** built on Manifest V3. It connects browser workflows (meeting notes in web apps, PRs, issues, project trackers) to the authoritative macOS companion app over `butler-bridge` (`chrome.runtime.connectNative`) without passive surveillance, DOM wrapper corruption, or broad host permissions.

- **MVP North Star Vertical:** Allow a knowledge worker to start `"Meeting note to project update"` directly from a browser page or selection, inspect the proposed DAG plan, grounded citations, draft, and field-level `Projects` database preview inside the Chrome Side Panel, approve writes explicitly, and view the live audit trail—completing the flow in **under 3 minutes** with **0 unapproved external writes**.

---

## 2. Scope, Permissions & Non-Goals

### In Scope (MVP)
1. **Least-Privilege Manifest V3:** Request **only** `activeTab`, `scripting`, `sidePanel`, `contextMenus`, `storage`, and `nativeMessaging` (plus narrow `optional_host_permissions` granted per connector).
2. **Explicit Capture Entry Points:**
   - Toolbar action: `"Start workflow"` (opens Side Panel).
   - Context-menu action: `"Turn selection into workflow"` (captures selected text + page metadata).
   - Keyboard shortcut (`_execute_action` / toggle capture/side panel).
3. **Quiet Reveal-Then-Decide Surfaces:**
   - `chrome.action` badge (`1` when suggestion is active; hidden at `0`, zero floating third-party page overlays).
   - Toolbar Popup (`[PROTO]` fast preview: 1 action, 1 destination, 1 checkable reason, `Open` / `Dismiss suggestion`, `Escape` preserves candidate).
   - Side Panel Workflow Console (detected intent, editable DAG plan, extracted facts with source citations, draft, field-level DB diff preview, `Approve` / `Edit` / `Change target` / `Cancel`, audit trail).
   - Connector Badge showing supported site status and active permission scope.
4. **Typed Web Connectors:** Notion web (or Notion API via macOS) + one work tool (Linear, Jira, or Google Docs) conforming to `ChromeConnectorContract`.
5. **Non-Invasive Anchoring & A11y:** Isolated-world `CSS.highlights` + W3C Web Annotation fail-closed anchoring off the keystroke path, plus WCAG 2.2 `1.4.13` and `2.5.8` compliance.

### Explicitly Out of Scope (v1 Non-Goals)
- Forbidden MV3 permissions: `tabs`, `cookies`, `webRequest`, `webRequestBlocking`, `clipboardRead`, `<all_urls>`, or broad `host_permissions`.
- Generic cross-site DOM automation or auto-submitting forms/comments/posts.
- Passive background page scraping, continuous `MutationObserver` scanning, or keystroke/IME listeners. (The hybrid listening mode in §2.1 observes structural navigation signals only, never page content.)
- Injecting persistent wrapper DOM nodes (`<span>`, `<mark>`) into host or `contenteditable` elements.
- Storing long-term workflow memory, LLM keys, or credentials inside the browser extension.

### 2.1 Presence: Listening ⇄ Building (hybrid, approved 2026-12-02)
- **Compact popup (288 px):** a two-position mode dial (Listening / Building), a one-line window/tab context summary across all windows, then either the listening trail + learned habits or the in-progress recording with Save / Discard. Settings are a single in-place view: kill switch, learning opt-in, cursor visibility, watched sites.
- **Starter options:** first run offers preset sites (GitHub, Linear suggested; Notion, Google Docs, ChatGPT, Claude available) plus cursor and learning toggles. Nothing runs until Chrome grants each origin.
- **On-page presence cursor:** brass bead while listening; carmine pill with step count while building, leaving cross-stitches joined by a dashed thread that age out after 9 s. Granted origins only, closed shadow root, `pointer-events: none`.
- **Settings mirror Butler for Mac:** `enabled`, `learningEnabled`, `consentGeneration` come from `hello_ack`/`consent_update` and are written back as `consent_update`; a `chrome.storage.local` cache covers the Mac app being offline. Chrome-only keys: `showCursor`, `siteIds`, `onboarded`.
- **Open item:** saved workflow recordings are held in `chrome.storage.local` (max 20) until `butler-bridge` gains a message type for workflow drafts.

---

## 3. Structured Software Engineering Process (Contract-First -> Phased Delivery)

Development strictly follows **contract-first TypeScript/Zod definitions, MV3 Service Worker state resilience, zero-DOM-mutation rendering, and automated Playwright/A11y verification**:

### Stage 0: Data Models & Contracts (Prerequisite Before Phase 1 Code)
Mirror canonical `shared/schemas/` definitions as strict TypeScript types + runtime **Zod** validators inside `core/chrome/workflow-mirror/src/contracts/` (verified by `.agents/skills/butler-contracts`):
1. **`BridgeEnvelope`:** `protocolVersion: 1`, `msgId`, `sourceClient: 'chrome'`, `generation`, `sentAtMs`, `type` (`hello | hello_ack | context_event | candidate_offer | candidate_clear | preview_decision | execute_action | action_result | consent_update`), `payload`.
2. **`BrowserSnapshot`:** `tabId`, `windowId`, `origin`, `normalizedPath`, `domVersion`, `generation`, `capturedAtMs` (never raw HTML dumps or form passwords).
3. **`TaskEnvelope` Origin & Input Fragment:** `{ surface: 'chrome', app, document_id, url, selection_range }` + `{ input_id, type, source, content_ref, permissions }` sent to macOS on explicit invocation.
4. **`ChromeConnectorContract`:** `connector_id`, `name`, `version`, `url_patterns`, `capabilities[]`, `preferred_transport: 'api'`, `fallback_transport: 'none'`, `write_policy: 'approval_required'`, `required_permissions[]`, `data_retention: 'task_only'`.
5. **`W3CAnchor`:** `domVersion`, `exact` quoted span, `prefix`, `suffix` (fail closed if ambiguous).

**Engineering Best Practices Enforced Throughout:**
- **MV3 Ephemeral Service Worker Discipline:** Store zero critical long-term state only in volatile globals without recovery; on Service Worker wake, `BridgeClient` re-handshakes (`hello` -> `hello_ack`) and drops any stale pre-sleep `generation` tokens.
- **Strict World & Authority Separation:** Content scripts (`ISOLATED` world) have zero `nativeMessaging` or external fetch privileges; only `ChromeActionRunner` in the Service Worker executes allow-listed `web.*` actions after revalidating `generation`, tab focus, and `https:`/localhost URLs.
- **Off-Keystroke Budget:** Never attach `keydown`, `input`, `compositionupdate`, or `selectionchange` handlers that mutate UI or call the bridge; schedule active-anchor re-checks exclusively via debounced `requestIdleCallback`.

---

## 4. Phased Functional Requirements & Engineering Gates

### Phase 1 (`[PROTO]`): Thin MV3 Shell, Badge/Popup & Explicit Capture
*Detailed tasks: [phase-1-mv3-proto-and-capture.md](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-1-mv3-proto-and-capture.md)*
- **FR-1.1:** Minimal `manifest.json` (MV3), `"Start workflow"` toolbar action, `"Turn selection into workflow"` context menu, and keyboard shortcut.
- **FR-1.2:** `TabContextAdapter` + `SessionController` with monotonic `generation`, 750 ms evaluation cap, 2-minute expiry, and per-`(tabId, origin+path, domVersion)` dismissal suppression.
- **FR-1.3:** `chrome.action` badge (`1`) + `Esc`-safe Toolbar Popup matching the 3-outcome contract (`Open`, `Dismiss suggestion`, `Escape` preserves).
- **Gate:** All 7 keyboard/focus smoke tests pass against a local `Client call — December 1` fixture page; `.agents/hooks/chrome-guard.py --scan` passes.

### Phase 2 (`[MVP]`): Side Panel Console, `butler-bridge` Client & Connectors
*Detailed tasks: [phase-2-side-panel-and-bridge.md](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-2-side-panel-and-bridge.md)*
- **FR-2.1:** `BridgeClient` (`chrome.runtime.connectNative("com.metacogna.butler.bridge")`) handling `hello_ack`, `context_event`, `candidate_offer`/`clear`, `preview_decision`, `execute_action`, and immediate `consent_update` / kill-switch propagation.
- **FR-2.2:** React 19 + Tailwind CSS v4 Side Panel Console (in `core/chrome/workflow-mirror/`) rendering intent, editable DAG steps, source-cited extracted facts, draft, field-level DB diff preview, `Approve`/`Edit`/`Change target`/`Cancel`, and Audit Trail.
- **FR-2.3:** Connector Badge + `ChromeActionRunner` (`web.capture_selection`, `web.read_page_context`, `web.open_url`, `web.draft_content` without auto-submit) + Notion web & 1 additional connector (Linear/Jira/Docs) via `optional_host_permissions`.
- **Gate:** Browser-captured meeting note runs end-to-end through macOS companion and updates `Projects` DB after Side Panel approval; `butlerInitiated: true` prevents self-training.

### Phase 3 (`[MVP]` -> `[PROD]`): Non-Invasive DOM Anchors & WCAG 2.2
*Detailed tasks: [phase-3-dom-anchors-and-a11y.md](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-3-dom-anchors-and-a11y.md)*
- **FR-3.1:** Render prose/source citations exclusively via `CSS.highlights` + `Range` with zero host DOM wrapper nodes.
- **FR-3.2:** Re-anchor via debounced `requestIdleCallback`; fail closed (remove highlight) on ambiguous matches.
- **FR-3.3:** Add explicit `Butler: Inspect Selection` command (never triggered on drag-select).
- **FR-3.4:** Meet **WCAG 2.5.8** (`>= 24 x 24` CSS px pointer targets) and **WCAG 1.4.13** (dismissible, hoverable, persistent cards), plus 200% zoom, High Contrast, and screen-reader QA.
- **Gate:** Zero typing latency regression on large `contenteditable` pages; `axe-core` + keyboard + screen-reader checks pass.

### Phase 4: MV3 Resilience, Privacy Audit & Cross-Tool Pilot
*Detailed tasks: [phase-4-hardening-and-pilot.md](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-4-hardening-and-pilot.md)*
- **NFR-4.1 (Latency):** `< 150 ms` p95 from toolbar/shortcut activation to visible Popup/Side Panel for ready candidates.
- **NFR-4.2 (Resilience):** Clean `butler-bridge-host` exit on SW sleep; graceful silent `idle` when macOS host is offline (explicit message only on user click).
- **NFR-4.3 (Privacy & Safety):** Automated verification of zero forbidden permissions, zero password/incognito leaks, `task_only` retention, and `0` unapproved writes in cross-tool pilot (`>= 70%` plan acceptance, `>= 80%` write approval).

---

## 5. Distribution & Release Requirements (`plans/STACK.md`)

- **Local Pilot / Unpacked Build:** Deterministic Vite MV3 `dist/` with pinned extension `"key"` in dev manifest so extension ID matches `NativeMessagingHosts` `allowed_origins`.
- **Chrome Web Store (Unlisted Pilot -> Public):** Zero `eval`/remote scripts, minimal baseline permissions, single-purpose description matching Side Panel workflow capture & review.
- **Enterprise Policy (Optional):** `ExtensionInstallForcelist` CRX paired with system-level `/Library/Google/Chrome/NativeMessagingHosts/` manifest.
- **Automated Gate:** `python3 .agents/skills/butler-chrome-dev/scripts/verify_chrome.py --run-tests` and `butler-verify-gate` pass before release.
