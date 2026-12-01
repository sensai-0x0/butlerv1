---
title: "Task List — Butler Chrome MV3 Extension (`core/chrome`)"
branch: "docs/task-lists"
prd: "./PRD.md"
agents: "./AGENTS.md"
---

# Chrome MV3 Extension Task List (`core/chrome/`)

Derived from [core/chrome/PRD.md](./PRD.md), [core/chrome/AGENTS.md](./AGENTS.md), and [plans/chrome/phase-1..4](../../plans/chrome/README.md). Tasks use **`x.0` Parent / `x.y` Child** numbering aligned with Stage 0 (`shared/schemas/`) through Phase 4 (`M6`).

---

## 0.0 Stage 0: Data Models & Cross-Boundary Contracts (Contract-First)
- [x] **0.1 Canonical JSON Schemas:** Lock Draft 2020-12 schemas under `shared/schemas/` (`BridgeEnvelope`, `BrowserSnapshot`, `TaskEnvelope`, `ChromeConnectorContract`, `W3CAnchor`, `Candidate`, `OpenResult`).
- [x] **0.2 `core/chrome/workflow-mirror/src/contracts/` TypeScript + Zod bindings:** Implement strict TypeScript interfaces and runtime Zod schemas mirroring all 15 `shared/schemas/*.schema.json` contracts, plus Vitest unit tests verifying valid/invalid `BridgeEnvelope`, per-type payloads (`BridgePayloadByType`), `BrowserSnapshot`, and schema fixture parity.
- [x] **0.3 Build & test scaffold:** Configure `core/chrome/workflow-mirror/package.json` (`TypeScript ~5.8 strict`, `Vite 6`, `React 19`, `Tailwind CSS v4`, `Zod`, `Zustand`, `WXT`, `Vitest`, `Playwright`, `Bun only`) with `bun run build` and `bun run lint` passing (`dist/`).

---

## 1.0 Phase 1 (`[PROTO]`): Thin MV3 Shell, Badge/Popup & Explicit Capture (`M3`)
- [ ] **1.1 Least-privilege `manifest.json`:** Declare MV3 in `core/chrome/workflow-mirror/` with **only** `activeTab`, `scripting`, `sidePanel`, `contextMenus`, `storage`, and `nativeMessaging` (strictly excluding `tabs`, `cookies`, `webRequest`, `clipboardRead`, `<all_urls>`), plus pinned dev `"key"` for deterministic Native Messaging `allowed_origins`.
- [ ] **1.2 Explicit entry points:** Register `"Start workflow"` toolbar action, `"Turn selection into workflow"` context menu, and keyboard shortcut (`_execute_action`)—capturing title, URL, selection, or visible text **only on explicit invocation**.
- [ ] **1.3 Service Worker `TabContextAdapter` & `SessionController`:** Emit normalized `BrowserSnapshot`s, manage monotonic `generation` invalidation, enforce 750 ms evaluation cap, 2-minute candidate expiry, and per-`(tabId, origin+path, domVersion)` dismissal suppression.
- [ ] **1.4 Quiet action badge & `Esc`-safe Toolbar Popup:** Show `1` on `chrome.action` badge when active (hidden at `0`, zero floating third-party overlays); render React Popup with 1 action, 1 destination, 1 checkable reason (`Open` / `Dismiss suggestion` / `Esc` preserves candidate).
- [ ] **1.5 Isolated fixture & 7-case smoke test:** Verify all 7 smoke tests (typing silence, badge without focus steal, `Esc` recovery, single-action open, `Dismiss` suppression, navigation invalidation, unmatched page fallback) against a local `Client call — December 1` HTML fixture and `chrome-guard.py --scan`.

---

## 2.0 Phase 2 (`[MVP]`): Side Panel Console, `butler-bridge` Client & Connectors (`M3`)
- [ ] **2.1 `BridgeClient` (`connectNative`):** Connect MV3 Service Worker to `"com.metacogna.butler.bridge"`, run `hello` -> `hello_ack` policy sync, send `context_event`, handle `candidate_offer`/`candidate_clear`, dispatch `preview_decision`, and honor `consent_update` / kill-switch immediately.
- [ ] **2.2 Side Panel Workflow Console:** Build `ui/sidepanel/` (React 19) displaying detected intent, editable/reorderable DAG plan, extracted facts with source citations, generated draft, field-level `Projects` DB diff preview, explicit `Approve` / `Edit` / `Change target` / `Cancel`, and live task Audit Trail.
- [ ] **2.3 `ChromeActionRunner` & `butlerInitiated` guard:** Isolate all browser side effects (`web.capture_selection`, `web.read_page_context`, `web.open_url`, `web.draft_content` without auto-submit) behind `generation`, active tab, and `https:`/localhost allowlist rechecks; stamp `butlerInitiated: true` on Butler-triggered tab actions.
- [ ] **2.4 Connector Badge & scoped web connectors:** Show supported-site status & scope in Connector Badge; ship Notion web (or API via macOS) + one work tool (Linear, Jira, or Google Docs) under `optional_host_permissions` conforming to `ChromeConnectorContract` with **zero generic DOM automation**.
- [ ] **2.5 End-to-end browser vertical gate:** Start `"Meeting note to project update"` from Chrome on the `Client call — December 1` fixture, review & approve in Side Panel, and verify macOS DB write completes in `< 3 minutes` with `0` unapproved writes.

---

## 3.0 Phase 3 (`[MVP]` -> `[PROD]`): Non-Invasive DOM Anchors & WCAG 2.2 (`M3`, `M5`)
- [ ] **3.1 Isolated-world `CSS.highlights` renderer:** Implement `src/content/` in `ISOLATED` world rendering verified source spans via `CSS.highlights` + `Range` with **zero persistent wrapper DOM nodes** (`<span>`, `<mark>`).
- [ ] **3.2 Fail-closed W3C Web Annotation anchoring:** Anchor spans by `domVersion`, `exact` quote, and `prefix`/`suffix` context; re-verify active anchors strictly via debounced `requestIdleCallback` (never synchronous on `keydown`, `input`, `compositionupdate`, or `selectionchange`), clearing highlights on ambiguity.
- [ ] **3.3 Explicit `Butler: Inspect Selection` command:** Gate selection inspection behind an explicit command/context-menu action—never open popups or transmit text on drag-select.
- [ ] **3.4 WCAG 2.2 & screen-reader QA:** Verify `>= 24 x 24` CSS px pointer targets (`WCAG 2.5.8`), dismissible/hoverable/persistent popovers (`WCAG 1.4.13`), 200% zoom/reflow, High Contrast, and `axe-core` + screen-reader announcements.

---

## 4.0 Phase 4: MV3 Resilience, Privacy Audit & Cross-Tool Pilot (`M6`)
- [ ] **4.1 Service Worker sleep/wake resilience:** Verify `butler-bridge-host` exits cleanly on SW suspension (zero orphan processes) and `BridgeClient` re-handshakes cleanly on wake while discarding stale pre-sleep `generation` tokens.
- [ ] **4.2 Graceful macOS-offline handling:** Ensure offline `bridge.sock` transitions Chrome silently to `idle` with bounded backoff (displaying `"Butler desktop companion is not running"` only if the user explicitly clicks the toolbar icon).
- [ ] **4.3 Latency, privacy & safety audit:** Verify `< 150 ms` p95 Popup/Side Panel open latency, zero forbidden permissions, zero password/incognito leaks, `task_only` retention, and `python3 .agents/skills/butler-chrome-dev/scripts/verify_chrome.py --run-tests` pass.
- [ ] **4.4 Cross-tool pilot & CWS/CRX packaging:** Validate `< 3 min` browser-to-macOS pilot metrics (`>= 70%` plan acceptance, `>= 80%` write approval, `0` unsafe actions), strip dev `"key"` for CWS `.zip`, and run `butler-verify-gate`.
