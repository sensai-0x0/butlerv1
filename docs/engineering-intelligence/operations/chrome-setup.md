---
title: Activating the Butler Chrome extension
scope: core/chrome/workflow-mirror
---

# Activating the Butler Chrome extension

How to test, build, load, and run the Butler MV3 extension (`core/chrome/workflow-mirror/`), and how to link it to Butler for Mac.

> **Status.** Matches `develop` as of December 2026: automatic bridge setup (pinned ID, manifest install on launch, offline reasons) and the redesigned popup and Workflow Mirror panel.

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

Without the Mac app the extension works on its own. To link the two:

1. Build and launch the Mac app (from `core/macos/`):
   ```sh
   make app && open .build/Butler.app
   ```
   (or build the `Butler` scheme in Xcode). The menu-bar logo appears.
2. That's it. On every launch Butler for Mac writes or repairs the bridge manifest for each installed Chromium-family browser: Google Chrome (plus Beta and Canary), Chromium, Microsoft Edge, Brave, and Vivaldi. The manifest allows the extension's pinned ID, `copcmgjiilhjekhdfafomgmflmjddaoj`.
3. The extension retries on its own after 1 s, 5 s, 15 s, 60 s, and then every 5 min. To connect right away, reload it on `chrome://extensions`.
4. The sync line reads **Settings synced with Butler for Mac**.

Workflow Mirror (**⌘⇧B**, then **⌘K** → **Settings**) shows the setup result under *Chrome connection*, for example "Chrome connection ready for Google Chrome." **Repair Chrome connection** runs the setup again. *Another extension build* allows one more extension ID; it is only needed for a build signed with a different key.

### What the sync line means

| Sync line | Cause | What to do |
|---|---|---|
| Settings synced with Butler for Mac | Connected. | Nothing. |
| Open Butler for Mac once to connect it to this browser. | No bridge manifest for this browser. | Launch Butler for Mac (it sets the browser up on launch), then reload the extension. |
| Butler for Mac doesn’t recognise this copy of the extension… | The manifest doesn't allow this extension's ID. | In Butler for Mac press **⌘K**, choose **Settings**, then **Repair Chrome connection**. For a differently signed build, add its ID under *Another extension build*. |
| Butler for Mac isn’t running. Showing your last synced settings. | The manifest is fine but the app isn't running. | Start Butler for Mac. |
| Can’t reach Butler for Mac. Showing your last synced settings. | Anything else. | Check the service-worker console (`chrome://extensions` → Butler → *service worker*) for the `bridge disconnected` message. |

### Notes

- **One ID everywhere.** The manifest `key` (public key in `shared/bridge/identity.json`) pins the ID, so `bun run dev`, `bun run build`, and any checkout location all get the same ID. The private key in `core/chrome/workflow-mirror/.keys/` is gitignored; it's only needed to pack a `.crx`.
- **Moving the app is fine.** The manifest points at the helper inside one specific `Butler.app`, but launching the app from its new location repairs it.
- **Chrome for Testing is left alone.** Playwright runs Google Chrome for Testing, and the e2e suite owns that browser's host folder, so tests never talk to a real Butler. Arc isn't covered yet.

See [`bridge-status.md`](./bridge-status.md) for what the bridge does and does not do yet, and [`shared/bridge/README.md`](../../../shared/bridge/README.md) for the protocol.

## Troubleshooting

| Symptom | Check |
|---|---|
| Popup is blank or stuck loading | Service-worker console for errors. Reload the extension. |
| No cursor on a site | The site is granted in Settings, Butler isn't paused, and "Show Butler on pages" is on. Reload the tab after granting. |
| `test:e2e` can't find Chromium | `bunx playwright install chromium` |
| `typecheck` complains about `.wxt` types | `bunx wxt prepare` |
| Sync stays offline | See [What the sync line means](#what-the-sync-line-means). The manifest is at `~/Library/Application Support/<browser>/NativeMessagingHosts/com.metacogna.butler.bridge.json`; its `allowed_origins` must include `chrome-extension://copcmgjiilhjekhdfafomgmflmjddaoj/`. |
