# Butler — Chrome MV3 Extension State (`core/chrome/`)

- **Last Updated:** `2026-12-02T04:20:00+10:30`
- **Active Phase:** `Phase 1` presence UI in place on WXT: popup (Listening ⇄ Building, starter sites, in-place settings mirrored from the Mac app), background controller + `BridgeClient`, runtime-registered presence cursor on granted origins. `bun run lint`, `typecheck`, `test` (38), `build`, and `test:e2e` (6) pass; `chrome-guard.py --scan` passes.
- **Remaining Next:** Live `butler-bridge` end-to-end test against `Butler.app`; bridge message type for saved workflow drafts (currently held in `chrome.storage.local`); extension icons; Side Panel console (Phase 2); axe-core + screen-reader QA of the popup.
