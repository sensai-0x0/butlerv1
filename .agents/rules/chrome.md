# Chrome MV3 Extension Rules (Butler / Workflow Mirror)

Applies to all work under `chrome/`, `manifest.json`, `background/`, `content/`, `connectors/`, and `ui/`.

## 1. Strict Manifest V3 Permission Bounds
- Request **only** the minimal baseline permissions:
  `activeTab`, `scripting`, `sidePanel`, `contextMenus`, `storage`, `nativeMessaging`.
- Use narrow `optional_host_permissions` only for user-enabled connectors (e.g., Notion web, Linear/Jira/Docs).
- **Strictly forbidden in v1:** `tabs`, `cookies`, `webRequest`, `webRequestBlocking`, `clipboardRead`, `<all_urls>`, and broad `host_permissions`.
- Never use MV2 APIs (`chrome.tabs.executeScript`, persistent background pages), `eval`, `new Function`, or remote code execution.

## 2. Non-Invasive DOM & Off-Keystroke Execution
- Content scripts must run in the `ISOLATED` world and **never inject persistent wrapper DOM nodes** (`<span>`, `<mark>`, etc.) into host or `contenteditable` elements.
- Use native **`CSS.highlights` (`Highlight` API)** + `Range` objects with W3C Web Annotation anchors (`domVersion`, quoted text, prefix/suffix context), failing closed (removing the highlight) when ambiguous.
- Never run detection, DOM scanning, or bridge messaging synchronously on `keydown`, `input`, `compositionupdate`, or `selectionchange`. Only schedule active-anchor invalidation via debounced `requestIdleCallback`.
- Never auto-open menus or transmit text on drag-select; selection inspection must be explicitly invoked (`"Turn selection into workflow"` / `Butler: Inspect Selection`).

## 3. Thin Capture-and-Review Boundary & Connectors
- Capture page title, URL, selected text, or visible text **only after explicit user invocation** (`activeTab`).
- Keep workflow planning, LLM orchestration, credentials, and long-term memory on the macOS companion app via `chrome.runtime.connectNative("com.metacogna.butler.bridge")` (`butler-bridge`). Never connect to `http://localhost` or `ws://localhost` ports.
- Do not implement generic cross-site DOM automation in v1; use typed connectors (`preferred_transport: "api"`, `write_policy: "approval_required"`, `data_retention: "task_only"`). Never auto-submit forms, comments, or posts without explicit user approval in the Side Panel.

## 4. Quiet UI, Latency & WCAG 2.2 Accessibility
- Passive cue is `chrome.action` badge (`1`)—silent at `0`, zero floating third-party page overlays.
- `Escape` in Popup closes cleanly without dismissing the candidate or recording negative preference feedback; `Dismiss suggestion` suppresses only `(tabId, origin+path, domVersion)`.
- Target `< 150 ms` p95 Popup/Side Panel open latency for ready candidates.
- All owned controls must meet **WCAG 2.5.8** (`>= 24 x 24` CSS px target size) and **WCAG 1.4.13** (hover/focus cards must be dismissible, hoverable, and persistent).
- Propagate `butlerInitiated: true` on Butler-driven tab opens/focuses and obey `consent_update` / kill-switch broadcasts from macOS immediately.
