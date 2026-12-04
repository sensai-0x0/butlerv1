# AGENTS.md — `core/chrome`

Concise operating instructions and best practices for agents working on the Butler Chrome Manifest V3 extension under `core/chrome/`.

Inherits root [AGENTS.md](../../AGENTS.md) and [.agents/rules/chrome.md](../../.agents/rules/chrome.md).

## 1. Architecture, Stack & MV3 Permissions
- **Application & Stack:** `core/chrome/workflow-mirror/` is a **WXT (Vite) MV3 extension with TypeScript** (`src/entrypoints/` for background, popup, and the runtime-registered `presence.content`; pure logic in `src/core/` with Vitest; Playwright e2e in `tests/e2e/`) (`strict: true`, React 19, Vite 6, Tailwind CSS v4, Zod runtime validation, Zustand, `@types/chrome`), configured via project-referenced `tsconfig.json` (`tsconfig.app.json` + `tsconfig.node.json`) and built into zero-`eval` MV3 bundles across `background/`, `content/`, `connectors/`, and `ui/`.
- **Package Manager (`bun` only):** Exclusively use **`bun`** (`bun install`, `bun add`, `bun remove`, `bun run build`, `bun run lint`, `bun run test`, `bun run test:e2e`, `bunx`) and `bun.lock` inside `core/chrome/workflow-mirror/`. **Never** use `npm`, `npx`, `yarn`, or `pnpm`, and never commit `package-lock.json`, `yarn.lock`, or `pnpm-lock.yaml`. Vitest and Playwright run on Node, so `nvm use` (Node 26.14.0 from `.nvmrc`) before `bun run test` or `bun run test:e2e`.
- **Minimal permissions only:** Request only `activeTab`, `scripting`, `sidePanel`, `contextMenus`, `storage`, and `nativeMessaging` in `manifest.json`, with narrow `optional_host_permissions` only for user-enabled connectors.
- **Strictly forbidden in v1:** `tabs`, `cookies`, `webRequest`, `webRequestBlocking`, `clipboardRead`, `<all_urls>`, broad `host_permissions`, MV2 APIs (`chrome.tabs.executeScript`, persistent background pages), `eval`, `new Function`, or remote code.

## 2. Non-Invasive DOM & Off-Keystroke Execution
- **Isolated world & zero DOM wrappers:** Run content scripts in the `ISOLATED` world and never inject persistent wrapper nodes (`<span>`, `<mark>`, etc.) into host or `contenteditable` elements.
- **CSS Custom Highlights:** Render source spans via `CSS.highlights` + `Range` using W3C Web Annotation anchors (`domVersion`, quoted text, prefix/suffix). Fail closed (clear highlight) on ambiguous matches.
- **Off the keystroke path:** Never run DOM scanning, detection, or bridge messaging synchronously on `keydown`, `input`, `compositionupdate`, or `selectionchange`. Schedule anchor invalidation only via debounced `requestIdleCallback`.
- **Explicit capture only:** Capture page title, URL, selection, or visible text only after explicit user invocation (`activeTab`)—never auto-open menus or transmit text on drag-select.

## 3. Thin Boundary, Bridge & Quiet Accessible UI
- **macOS owns the brain:** Keep workflow planning, LLM orchestration, credentials, and long-term memory on macOS via `chrome.runtime.connectNative("com.metacogna.butler.bridge")` (`butler-bridge`). Never connect to `http://localhost` or `ws://localhost`.
- **Typed connectors only:** Use typed API connectors (`preferred_transport: "api"`, `write_policy: "approval_required"`, `data_retention: "task_only"`). No generic cross-site DOM automation or auto-submitting forms/posts without explicit Side Panel approval.
- **Quiet UI & latency:** Use `chrome.action` badge (`1`, silent at `0`; step count while building); target `< 150 ms` p95 Popup/Side Panel open latency.
- **Presence cursor & listening (hybrid):** The only on-page overlay is the presence cursor (`src/content/`), registered at runtime only for user-granted preset origins, rendered in a closed shadow root with `pointer-events: none`, framework-free. Listening records structural signals only (see `.agents/rules/chrome.md` §3). Settings `enabled`/`learningEnabled`/`consentGeneration` are owned by the Mac app and mirrored via `hello_ack`/`consent_update`.
- **Clean dismissal:** `Escape` closes Popup without dismissing the candidate or recording negative preference feedback; `Dismiss suggestion` suppresses only `(tabId, origin+path, domVersion)`.
- **WCAG 2.2 & consent propagation:** Ensure controls meet WCAG 2.5.8 (`>= 24 x 24` CSS px) and WCAG 1.4.13 (dismissible, hoverable, persistent cards). Propagate `butlerInitiated: true` on Butler tab opens/focuses and obey macOS `consent_update` / kill-switch broadcasts immediately.

## 4. Verification & Logging
- Before finishing changes, run from repo root (and `core/chrome/workflow-mirror/`):
  - `bun install --frozen-lockfile` (update `bun.lock` via `bun install` when dependencies change), `bun run build` (`tsc -b && vite build`), and `bun run lint` in `core/chrome/workflow-mirror/`
  - `python3 .agents/hooks/chrome-guard.py --scan`
  - `python3 .agents/skills/butler-chrome-dev/scripts/verify_chrome.py` (add `--run-tests` when running `bun` build/lint/test checks)
- Record completed work in [plans/PROGRESS.md](../../plans/PROGRESS.md) and update [plans/STATE.md](../../plans/STATE.md).

## Extension identity

- The manifest `key` in `wxt.config.ts` pins the extension ID (`copcmgjiilhjekhdfafomgmflmjddaoj`). Its source of truth is `shared/bridge/identity.json`; `src/contracts/identity.ts` and Swift `BridgeIdentity` are tested against it.
- The matching private key lives in `workflow-mirror/.keys/butler-extension-dev.pem` and is gitignored. It is only needed to pack a `.crx`. Never commit it; if it's lost, unpacked builds keep working because only the public key affects the ID.
- Never change the key casually: a new key means a new ID, and every installed Butler for Mac would need to allow it.
