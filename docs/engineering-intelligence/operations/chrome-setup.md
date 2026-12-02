---
title: Activating the Butler Chrome extension
scope: core/chrome/workflow-mirror
---

# Activating the Butler Chrome extension

How to test, build, load, and run the Butler MV3 extension (`core/chrome/workflow-mirror/`), and how to link it to Butler for Mac.

> **Status.** Matches the redesigned popup and Mac panel (December 2026). Older notes about the `feat/brand-logo` branch no longer apply.

## What you get

- **Toolbar popup.** A small panel with two modes: **Listening** (Butler notices which pages you move between) and **Building** (you record steps into a named workflow draft). Every setting sits in one **Actions** list (⌘K), and the footer shows whether Butler for Mac is connected. Each stretch of browsing is shown as a run, named as a workflow when Butler recognises it.
- **Presence cursor.** A small Butler mark that follows you on sites you have allowed. It is registered at runtime, only on sites you grant.
- **No host access by default.** The manifest asks only for `storage`, `nativeMessaging`, `scripting`, and `activeTab`. Sites (GitHub, Linear, Notion, Google Docs, ChatGPT, Claude) are *optional* host permissions, which Chrome asks you about one site at a time.

## Prerequisites

| Need | Version / note |
|---|---|
| [bun](https://bun.sh) | Use bun only, never npm/yarn/pnpm. |
| Google Chrome | 116 or newer (`minimum_chrome_version`). |
| Playwright Chromium | Only for e2e tests: `bunx playwright install chromium`. |
| Butler for Mac | Optional. Only needed for settings sync (see [Linking to Butler for Mac](#linking-to-butler-for-mac)). |

## 1. Install

```sh
cd core/chrome/workflow-mirror
bun install          # also runs `wxt prepare` (generates .wxt/ types)
```

## 2. Test

All commands run from `core/chrome/workflow-mirror/`.

```sh
bun run lint         # ESLint, zero warnings allowed
bun run typecheck    # wxt prepare && tsc --noEmit
bun run test         # Vitest unit tests (src/**/*.test.ts)
bun run test:e2e     # production build, then Playwright drives the real popup
```

Run a single unit test file or case:

```sh
bunx vitest run src/core/presence.test.ts
bunx vitest run src/core/presence.test.ts -t "learns transitions"
```

Run a single e2e test:

```sh
bun run build && bunx playwright test tests/e2e/popup.spec.ts -g "opens actions"
```

How the e2e tests work: `tests/e2e/fixtures.ts` launches a fresh, headless Chromium profile with `--load-extension=.output/chrome-mv3`. It reads the extension ID from the service worker URL and opens `chrome-extension://<id>/popup.html`, then repeats each spec in light and dark colour schemes. Because it loads the built output, `bun run build` must run first; `test:e2e` does that for you. Traces for failed runs are kept in `test-results/`.

MV3 guardrails (run from the repo root). This scan catches forbidden permissions, remote code, and similar problems:

```sh
python3 .agents/hooks/chrome-guard.py --scan core/chrome
```

Before you push, all five should pass: lint, typecheck, unit, e2e, guard.

## 3. Launch

### Option A: development, with auto-reload

```sh
bun run dev
```

WXT builds into `.output/chrome-mv3-dev/`, opens a separate Chrome window with the extension already loaded, and reloads it whenever you save. That browser profile is temporary. Grants and settings don't carry over to your everyday Chrome.

### Option B: load the production build into your own Chrome

```sh
bun run build        # → .output/chrome-mv3/
```

1. Open `chrome://extensions`.
2. Turn on **Developer mode** (top right).
3. Click **Load unpacked** and choose `core/chrome/workflow-mirror/.output/chrome-mv3`.
4. Pin **Butler** from the puzzle-piece menu so the logo appears in the toolbar.
5. After each rebuild, click the reload icon on the Butler card (or press ⌘R on `chrome://extensions`).

To share a build as a zip: `bun run zip` writes `.output/workflow-mirror-<version>-chrome.zip`.

## 4. First run

1. Click the Butler icon. The popup opens on **Where should Butler listen?**
2. Pick sites. GitHub and Linear are suggested, and nothing is active until you allow it.
3. Chrome shows a permission prompt for the selected sites. Allow them.
4. The popup switches to **Listening**. Browse one of the allowed sites and you'll see the presence cursor. The popup shows the active site and the steps it has noticed.
5. To record a workflow, switch the mode dial to **Building** (it works from the keyboard too). Do the steps, then save them under a name or discard them.

The **Settings** sheet (gear icon) lets you pause Butler, hide the cursor, change sites, and turn learning on or off. Turning learning off deletes everything learned so far. Esc closes the sheet.

## Linking to Butler for Mac

Without the Mac app the extension works on its own. The sync line reads *"Butler for Mac isn't running. Showing your last synced settings."* To link the two:

1. Build and launch the Mac app (from `core/macos/`):
   ```sh
   make app && open .build/Butler.app
   ```
   (or build the `Butler` scheme in Xcode). The menu-bar logo appears.
2. In `chrome://extensions`, copy Butler's **ID**.
3. Open Butler for Mac with **⌘⇧B** (or click the menu-bar logo), press **⌘K**, choose **Settings**, paste the ID under **Connect Chrome**, and click **Connect**.
   This writes `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.metacogna.butler.bridge.json`, which points at `Butler.app/Contents/Helpers/butler-bridge-host`.
4. Reload the extension on `chrome://extensions`. The extension also retries by itself after 1 s, 5 s, 15 s, 60 s, and then every 5 min.
5. The sync line should now read **Settings synced with Butler for Mac**.

### Gotchas

- **The extension ID depends on the folder.** There is no pinned `key` in the manifest, so the ID comes from the absolute path of the unpacked folder. `bun run dev` (`chrome-mv3-dev`) and `bun run build` (`chrome-mv3`) get **different IDs**, and so does a checkout somewhere else. Install the bridge manifest again for whichever one you load.
- **The manifest points at one specific `Butler.app`.** If you move the app or rebuild it elsewhere (for example Xcode's DerivedData instead of `.build/`), click **Connect** again in Settings from the copy you'll run.
- **Only Google Chrome is supported.** The manifest goes in Chrome's folder only. `bun run dev` opens Google Chrome, so it can connect once you install the manifest with the *dev* ID. Chromium (including the Playwright browser), Chrome Canary, Edge, Brave, and Arc look in their own folders, so they stay offline.
- **"Offline" covers several different causes.** The popup can't yet tell apart "host not installed", "ID mismatch", and "Mac app not running". Check the service-worker console (`chrome://extensions` → Butler → *service worker*) for the `bridge disconnected` reason.

See [`bridge-status.md`](./bridge-status.md) for what the bridge does and does not do yet, and [`shared/bridge/README.md`](../../../shared/bridge/README.md) for the protocol.

## Troubleshooting

| Symptom | Check |
|---|---|
| Popup is blank or stuck loading | Service-worker console for errors. Reload the extension. |
| No cursor on a site | The site is granted in Settings, Butler isn't paused, and "Show Butler on pages" is on. Reload the tab after granting. |
| `test:e2e` can't find Chromium | `bunx playwright install chromium` |
| `typecheck` complains about `.wxt` types | `bunx wxt prepare` |
| Sync stays offline | See [Gotchas](#gotchas). Confirm the JSON file exists and its `allowed_origins` matches `chrome-extension://<current-id>/`. |
