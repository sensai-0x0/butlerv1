# Butler — macOS Application State (`core/macos/`)

- **Last Updated:** `2026-12-02T17:40:00+10:30`
- **Active Phase:** `Phase 2 (M2/M3)`; UI redesigned into the same panel as the Chrome popup.
- **Implemented & Verified:** 380×460 Raycast-style panel (`ButlerPanelView`): status pill mirrored from Chrome; Home with named Chrome runs and saved workflows; three-phase Review with one primary action each; Settings; Activity and undo; ⌘K actions; Escape peels back one layer. Theme generated from `shared/design/tokens.json`. The bridge tracks connected clients, pushes `consent_update`, accepts revisioned `activity_sync` and idempotent `workflow_saved` (stored as `user_saved` workflows, acknowledged with `workflow_ack`). `swift test`: 15 tests in 4 suites pass (the pre-existing `InMemoryStore` conformance break is fixed). `macos-guard.py --scan core/macos` passes.
- **Remaining for M2/M6:** Apple Notes / App Intents and live Notion connectors; live Chrome pairing test; workflow clustering and correction loop; Developer ID notarization and pilot.
