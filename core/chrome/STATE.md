# Butler — Chrome MV3 Extension State (`core/chrome/`)

- **Last Updated:** `2026-12-02T17:40:00+10:30`
- **Active Phase:** `Phase 1` presence UI, redesigned to match Butler for Mac (shared tokens; Raycast-style header, list and ⌘K action bar).
- **Implemented & Verified:** workflow runs (trail split on 10-minute pauses, each run named by the bundled naive Bayes recognizer from `mlOps/`, parity-tested against Python); Zustand stores in the background (`zustand/vanilla`, persistence as a subscriber) and popup (each `PresenceView` validated with Zod); typed bridge payloads for `activity_sync`, `workflow_saved` (outbox with `syncedAtMs`) and `workflow_ack`. `lint` (including token staleness), `typecheck`, `test` (52), `build`, `test:e2e` (6) and `chrome-guard.py --scan` pass.
- **Remaining Next:** live end-to-end test against a running `Butler.app`; page-area features so single-site workflows (PR review) can be recognised; Side Panel console; axe-core and screen-reader QA.
