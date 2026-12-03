# Test Infrastructure — Butler Chrome MV3 Extension (`E2E_TRACK`)

> **Status on `develop` (salvaged 2026-12-03 from `feat/m3-chrome-extension`, commit `cd0eaa2`).**
> This suite is written from the product spec ahead of the code, and it is not part of `test:e2e` or the verify gate.
> Its popup flow (SessionController, SuggestionCard, "Start workflow") was not carried over, because `develop` ships its own candidate flow (`background/candidate.ts`, `CandidateCard`).
> Expect failures until the matching milestones land. Measured on `develop` after a fresh `bun run build`:
> - `--project=e2e-suite --list`: 246 tests discovered.
> - `--grep @M0`: 15 passed and 5 failed. The F01 contract tests still read the old `shared/schemas/fixtures/bridge/` layout and the old payload shapes; the fixtures now live in `shared/bridge/fixtures/`.
> - `--project=smoke`: 1 of 7 passed. Cases 2 to 7 exercise the dropped SessionController popup.
> - The `PopupRequestSchema` save-name bounds (T2-F07-02) moved to `tests/unit/contracts/popup-request.test.ts`, because Playwright cannot load `@/contracts/messages`.


## 1. Test Philosophy
- **Opaque-Box & Requirement-Driven:** All tests in `core/chrome/workflow-mirror/tests/e2e-suite/` are derived strictly from product specifications (`core/chrome/PRD.md`, `core/chrome/task-list-chrome.md`, `plans/AGENT-PROMPT.md`, `shared/schemas/*.schema.json`, and `PROJECT.md`) without mirroring internal implementation structure.
- **Zero Trivial / Facade Assertions:** Every test asserts real observable outcomes—strict Zod `.strict()` schema parsing, `chrome.action` badge text/title, `chrome.runtime` IPC responses, `chrome.runtime.connectNative` wire frames, DOM wrapper counts (`span, mark`), `axe-core` accessibility audits, or CLI guardrail exit codes.
- **Progressive Testability (`@M0`–`@M4`):** Every test carries explicit milestone (`@M0`–`@M4`) and tier (`@tier1`–`@tier4`) tags so verified milestones can be gated incrementally while `M1`–`M4` surfaces land, culminating in a 100% full-suite pass in `FINAL` Phase 1.
- **Guardrail & Toolchain Compliance:**
  - TypeScript strict mode (`strict`, `verbatimModuleSyntax`, `noUncheckedIndexedAccess`, `erasableSyntaxOnly` discipline — zero `enum` or parameter properties).
  - ESLint `--max-warnings=0` (`react-hooks/rules-of-hooks` satisfied by naming Playwright fixture callbacks `provide` instead of `use`).
  - `.agents/hooks/chrome-guard.py --scan` compliant (zero literal loopback URLs, `.innerHTML =`, `insertAdjacentHTML(`, `eval(`, `new Function(`, or synchronous `keydown`/`input`/`compositionupdate`/`selectionchange` listeners).

---

## 2. 21-Feature Inventory & Coverage Matrix

| # | Feature | Milestone | Tier 1 (Happy Path) | Tier 2 (Boundary/Neg) | Tier 3 (Pairwise Cross-Feature) | Tier 4 Scenarios |
|---|---|---|---|---|---|---|
| F01 | Strict TS + Zod Contract Mirrors (`0.2`) | `@M0` | 5 (`T1-F01-01..05`) | 5 (`T2-F01-01..05`) | — | `T4-05` |
| F02 | Bun + React 19 + WXT + Test/A11y Scaffold (`0.3`) | `@M0` | 5 (`T1-F02-01..05`) | 5 (`T2-F02-01..05`) | — | `T4-12` |
| F03 | Least-Privilege MV3 `manifest.json` (`1.1`) | `@M1` | 5 (`T1-F03-01..05`) | 5 (`T2-F03-01..05`) | `T3-04`, `T3-23` | `T4-01`, `T4-10`, `T4-12` |
| F04 | Explicit User Entry Points (`1.2`) | `@M1` | 5 (`T1-F04-01..05`) | 5 (`T2-F04-01..05`) | `T3-01` | `T4-01`, `T4-02` |
| F05 | `TabContextAdapter` & `BrowserSnapshot` (`1.3`) | `@M1` | 5 (`T1-F05-01..05`) | 5 (`T2-F05-01..05`) | `T3-01`, `T3-02`, `T3-24` | `T4-01`, `T4-02`, `T4-08`, `T4-10`, `T4-11` |
| F06 | `SessionController` State Machine (`1.3`) | `@M1` | 5 (`T1-F06-01..05`) | 5 (`T2-F06-01..05`) | `T3-02`, `T3-03`, `T3-08`, `T3-17` | `T4-03`, `T4-11` |
| F07 | Quiet Action Badge & `Esc`-Safe Popup (`1.4`) | `@M1` | 5 (`T1-F07-01..05`) | 5 (`T2-F07-01..05`) | `T3-03`, `T3-05`, `T3-14`, `T3-22` | `T4-03`, `T4-08`, `T4-09`, `T4-10` |
| F08 | `Client call — December 1` Fixture & 7-Case Smoke (`1.5`) | `@M1` | 5 (`T1-F08-01..05`) | 5 (`T2-F08-01..05`) | — | `T4-03` |
| F09 | `BridgeClient` (`connectNative`) (`2.1`) | `@M2` | 5 (`T1-F09-01..05`) | 5 (`T2-F09-01..05`) | `T3-05`, `T3-06`, `T3-18`, `T3-19` | `T4-01`, `T4-03`, `T4-04`, `T4-07`, `T4-08` |
| F10 | Side Panel Workflow Console (`2.2`) | `@M2` | 5 (`T1-F10-01..05`) | 5 (`T2-F10-01..05`) | `T3-06`, `T3-07`, `T3-09`, `T3-10`, `T3-15`, `T3-20` | `T4-01`, `T4-02`, `T4-04`, `T4-05`, `T4-07`, `T4-09` |
| F11 | `ChromeActionRunner` & `butlerInitiated` (`2.3`) | `@M2` | 5 (`T1-F11-01..05`) | 5 (`T2-F11-01..05`) | `T3-07`, `T3-08` | `T4-01`, `T4-04`, `T4-05`, `T4-11` |
| F12 | Connector Badge & Scoped Connectors (`2.4`) | `@M2` | 5 (`T1-F12-01..05`) | 5 (`T2-F12-01..05`) | `T3-04`, `T3-16`, `T3-24` | `T4-01`, `T4-04`, `T4-10` |
| F13 | End-to-End Browser Vertical Gate (`2.5`) | `@M2` | 5 (`T1-F13-01..05`) | 5 (`T2-F13-01..05`) | `T3-09`, `T3-21` | `T4-01`, `T4-02`, `T4-05` |
| F14 | Isolated-World `CSS.highlights` Renderer (`3.1`) | `@M3` | 5 (`T1-F14-01..05`) | 5 (`T2-F14-01..05`) | `T3-10`, `T3-11`, `T3-13` | `T4-01`, `T4-06`, `T4-09` |
| F15 | Fail-Closed W3C Web Annotation Anchoring (`3.2`) | `@M3` | 5 (`T1-F15-01..05`) | 5 (`T2-F15-01..05`) | `T3-11`, `T3-12` | `T4-02`, `T4-06` |
| F16 | Explicit `Butler: Inspect Selection` (`3.3`) | `@M3` | 5 (`T1-F16-01..05`) | 5 (`T2-F16-01..05`) | `T3-12`, `T3-16` | `T4-02`, `T4-06` |
| F17 | WCAG 2.2 & Screen-Reader QA (`3.4`) | `@M3` | 5 (`T1-F17-01..05`) | 5 (`T2-F17-01..05`) | `T3-14`, `T3-15` | `T4-09` |
| F18 | SW Sleep/Wake Resilience (`4.1`) | `@M4` | 5 (`T1-F18-01..05`) | 5 (`T2-F18-01..05`) | `T3-17`, `T3-18` | `T4-03`, `T4-07` |
| F19 | Graceful macOS-Offline Handling (`4.2`) | `@M4` | 5 (`T1-F19-01..05`) | 5 (`T2-F19-01..05`) | `T3-19`, `T3-20` | `T4-07`, `T4-08` |
| F20 | Latency, Privacy & Safety Audit (`4.3`) | `@M4` | 5 (`T1-F20-01..05`) | 5 (`T2-F20-01..05`) | `T3-13`, `T3-21`, `T3-22` | `T4-01`, `T4-04`, `T4-05`, `T4-06`, `T4-08`, `T4-11`, `T4-12` |
| F21 | Cross-Tool Pilot & CWS/CRX Packaging (`4.4`) | `@M4` | 5 (`T1-F21-01..05`) | 5 (`T2-F21-01..05`) | `T3-23` | `T4-10`, `T4-12` |
| **Total** | **21 Features** | **M0–M4** | **105** | **105** | **24** | **12** |

---

## 3. Test Architecture

### 3.1 Runner & File Layout
- **Playwright Project:** `core/chrome/workflow-mirror/playwright.config.ts` defines `{ name: 'e2e-suite', testDir: './tests/e2e-suite' }` (`workers: 1`, `timeout: 30_000`, `trace: 'retain-on-failure'`).
- **Vitest Isolation:** `core/chrome/workflow-mirror/vitest.config.ts` excludes `tests/e2e-suite/**` so unit and Playwright suites never collide.
- **Suite Files (`core/chrome/workflow-mirror/tests/e2e-suite/`):**
  - `fixtures.ts` — Launches Playwright persistent Chromium (`--disable-extensions-except`, `--load-extension=.output/chrome-mv3`), resolves `extensionId` and `serviceWorker`, exposes `installRoutes`, `openPopup`, `openSidePanel`, `getBadgeState`, and `readBuiltManifest`.
  - `fixtures-html.ts` — Deterministic static HTML fixtures (`CLIENT_CALL_DEC1_HTML`, `NOTION_PROJECTS_DB_HTML`, `LINEAR_ISSUE_HTML`, `AMBIGUOUS_PROSE_HTML`, `CROSS_ELEMENT_HTML`, `PASSWORD_SENSITIVE_HTML`, `EMPTY_NOTE_HTML`, `UNMATCHED_ARTICLE_HTML`, `buildLargeEditorHtml(5000)`) mapped to canonical HTTPS URLs (`FIXTURE_URLS`).
  - `mock-bridge.ts` — 4-byte LE `uint32` Native Messaging codec (`encodeNativeMessage`, `decodeNativeMessages`), strict schema builders (`buildBridgeEnvelope`, `buildCandidateOfferEnvelope`, `buildCanonicalTaskEnvelope`, `buildCanonicalProjectsRecord`, `buildW3CAnchor`), and controllable Service Worker `chrome.runtime.connectNative` mock (`installMockNativeHost`, `waitForMockHostHello`, `pushMockHostFrame`, `triggerMockHostDisconnect`, `getMockHostSnapshot`).
  - `test-helpers.ts` — Cross-platform helpers (`resolveBunBinary`, `runCli`, `openFixturePage`, `sendRuntimeMessage`, `getActiveTabId`, `selectTextInElement`, `completeM0Onboarding`, `readAllExtensionStorage`).
  - `tier1-feature-coverage.spec.ts` — 105 isolated happy-path tests (`T1-F01-01` .. `T1-F21-05`).
  - `tier2-boundary-corner.spec.ts` — 105 boundary/negative/error tests (`T2-F01-01` .. `T2-F21-05`).
  - `tier3-cross-feature.spec.ts` — 24 pairwise combination tests (`T3-01` .. `T3-24`).
  - `tier4-real-world.spec.ts` — 12 real-world multi-feature scenarios (`T4-01` .. `T4-12`).

### 3.2 `context.route` HTML Fixtures (Zero Network, Zero Loopback Literals)
`installRoutes()` intercepts `^https?://.+` in Playwright's `BrowserContext` and fulfills canonical URLs (`https://www.notion.so/fixtures/*`, `https://linear.app/team/*`, `https://github.com/*`, `https://example.com/*`) from memory. This satisfies `toPlace()`'s `http:`/`https:` check, `optional_host_permissions` scoping, and `activeTab` capture without external network access or banned loopback literals.

### 3.3 Mocked Native Messaging Host (`com.metacogna.butler.bridge`)
`installMockNativeHost(serviceWorker, options)` patches `chrome.runtime.connectNative` inside the MV3 Service Worker, intercepts `BridgeClient`'s reconnect attempt, records all outbound `BridgeEnvelope` frames, auto-replies `hello` -> `hello_ack` (or `MacHostUnavailableFrame` + `host_status: mac_not_running` + `onDisconnect`), and lets tests inject arbitrary `candidate_offer`, `candidate_clear`, `consent_update`, `execute_action`, `BridgeHostErrorFrame`, or malformed frames.

### 3.4 Extension-Tab Target Resolution, Latency, Packaging & Backoff Contracts
- **Extension-Tab Target Resolution (`openPopup()` / `openSidePanel()`):** In Playwright, `openPopup()` and `openSidePanel()` use `context.newPage()` to open `chrome-extension://<id>/popup.html` or `sidepanel.html` as a browser tab, shifting Chromium's `tabs.query({ active: true })` onto the `chrome-extension://` tab. Therefore, when `start_workflow`, `inspect_selection`, `get_popup_state`, `capture_page_context`, or `render_anchors` is dispatched from Popup or Side Panel, the Service Worker MUST honor an explicit `tabId` (e.g., `T2-F04-01` explicitly passes the `about:blank` `tabId`) or fall back to the last-focused non-`chrome-extension://` web tab (`TabContextAdapter.resolveActiveWebTabId()` / `getLastActiveWebTabId()`), never targeting `popup.html` or `sidepanel.html`.
- **Popup Open Latency (`< 150 ms`):** `T1-F20-01`, `T2-F20-01`, `T3-22`, and `T4-12` complete M0 onboarding (`completeM0Onboarding`) beforehand and reuse an already-created `Page` (navigating to `about:blank`, then timing `popup.goto(popupUrl)` -> `/Open/` visible) so Playwright `context.newPage()` / `setViewportSize()` CDP setup overhead is excluded from the `< 150 ms` extension render budget.
- **CWS Packaging (`package:cws`) & `.output/` Isolation:** `package.json`'s `package:cws` script produces a CWS `.zip` in `.output/` with `"key"` stripped from `manifest.json` and zero `.pem` files, and fails non-zero when `.output/chrome-mv3` is absent (`T2-F21-03`). `T2-F21-01` runs `package:cws` on demand if no `*cws*.zip` is present yet (requiring `.output/chrome-mv3/manifest.json`), so it works standalone. `T2-F21-03` stages `package.json`, `tsconfig.json`, `wxt.config.ts`, `scripts/` (when present), and a `node_modules` symlink into an isolated `.wxt/cws-missing-*` scratch directory—leaving `.output/` and `src/` absent—so the actual `package:cws` script executes against missing `.output/chrome-mv3` and must exit non-zero while producing zero `.zip` files. Tests invoking `verify_chrome.py --run-tests` (`T1-F20-05`) or `run_gate.py --run-tests` (`T1-F21-04`) set `test.setTimeout(180_000)` and run outside live Chromium contexts so `.output/chrome-mv3/` is never rebuilt mid-test while Chromium is open (`T4-12` runs `run_gate.py --json` while Chromium is open and runs `package:cws` after closing `popup`).
- **`BridgeClient` Backoff Timing:** `BridgeClient` uses `[1_000, 5_000, 15_000, 60_000]` ms reconnect backoff. Offline/recovery tests (`T1-F19-03`, `T1-F19-05`, `T2-F19-05`, `T3-19`, `T4-07`) set `test.setTimeout(60_000)` and wait deterministically via `expect.poll` / `25_000 ms` `waitForMockHostHello` windows.

---

## 4. Tier 4 Real-World Application Scenarios

| ID | Scenario | Features Exercised | Primary Verification Focus |
|---|---|---|---|
| `T4-01` | North-Star Meeting Note to `Q3 customer onboarding` Update | `#3,#4,#5,#9,#10,#11,#12,#13,#14,#20` | End-to-end capture, Side Panel diff, `CSS.highlights` (0 wrappers), `<3 min` approval |
| `T4-02` | Correction-Driven Learning & Partial Approval | `#4,#5,#10,#13,#15,#16` | `inspect_selection`, field edit (`Owner = Sam`), partial approve/skip (`step_create_issue` skipped) |
| `T4-03` | Quiet Notice -> `Esc` Deferral -> Dismiss Stale | `#6,#7,#8,#9,#18` | Typing silence, no focus steal, `Escape` preserves badge, `Dismiss` clears & suppresses |
| `T4-04` | Drafting a Linear Issue Update Safely | `#9,#10,#11,#12,#20` | `stage-draft` populates `#draft-textarea`, `butlerInitiated: true`, `0` form submits |
| `T4-05` | Schema Drift & Prompt-Injection Red-Team Defense | `#1,#10,#11,#13,#20` | Blocks `javascript:` (`rejected-target`), blocks `email.send` & `blocked` task (`Approve` disabled) |
| `T4-06` | Live Editing Prose Fail-Closed W3C Re-Anchoring | `#14,#15,#16,#20` | Highlights valid span, then clears fail-closed when duplicate edit makes anchor ambiguous |
| `T4-07` | SW Termination & Mac Companion Restart Recovery | `#9,#10,#18,#19` | Silent passive offline, explicit offline message, clean reconnect + `generation` sync |
| `T4-08` | Remote Kill-Switch & Privacy Purge | `#5,#7,#9,#19,#20` | `consent_update { enabled: false }` clears badge, exits Building, purges sensitive storage |
| `T4-09` | Keyboard-Only & Screen-Reader A11y at 200% Zoom | `#7,#10,#14,#17` | Dark + `forcedColors: 'active'`, 200% zoom, `axe-core` critical=0, zero overflow |
| `T4-10` | Presence Onboarding -> Selective Site Grant -> Building | `#3,#5,#7,#12,#21` | Onboarding checkboxes, Listening <-> Building dial, disabled `Save workflow` when empty |
| `T4-11` | Multi-Tab Switching & Password Tab Privacy Isolation | `#5,#6,#11,#20` | No title leakage, `<input type="password">` excluded from capture & connector checks |
| `T4-12` | Full Pre-Pilot Release Gate & CWS vs Unpacked Build | `#2,#3,#20,#21` | Pinned dev ID, `package:cws` `.zip`, `run_gate.py --json`, `<150 ms` ready open |

---

## 5. Coverage Thresholds

| Tier | Required Minimum | Implemented Count | Status |
|---|---|---|---|
| Tier 1 (Feature Coverage) | `>= 105` (`>= 5` × 21 features) | **105** | Satisfied |
| Tier 2 (Boundary & Corner) | `>= 105` (`>= 5` × 21 features) | **105** | Satisfied |
| Tier 3 (Cross-Feature Pairwise) | `>= 21` | **24** | Satisfied |
| Tier 4 (Real-World Scenarios) | `>= 11` (`max(5, ceil(21/2))`) | **12** | Satisfied |
| **Total E2E Suite** | **`>= 242`** | **246** | **Satisfied** |
