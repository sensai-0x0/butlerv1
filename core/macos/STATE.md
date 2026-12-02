# Butler — macOS Application State (`core/macos/`)

- **Last Updated:** `2026-12-02T19:00:00+10:30`
- **Active Phase:** `Phase 2 (M2/M3)` plus UI/UX phases 1–3 (selection assist, Butler panel, routines) and the unified design system.
- **Implemented & Verified:**
  - **Xcode App & Scheme:** `core/macos/Butler.xcodeproj` (`Butler` app target embedding `Contents/Helpers/butler-bridge-host`, `butler-bridge-host` CLI target, `ButlerTests`, shared `Butler.xcscheme`).
  - **Studio console** (`ButlerConsoleView`): native sidebar with guided Source → Plan → Review, editable citations and diffs, Library, Activity (now also showing what Chrome reports over `activity_sync`) and Settings, built from `UI/Components/ButlerPrimitives.swift` on the generated `DesignTokens`.
  - **Assist panel, routines, accessibility reader** (`UI/Panel`, `Routines`, `Accessibility`).
  - **Bridge:** typed end to end (`BridgePayload`), version negotiation, `inReplyTo`, push of consent and candidates, `workflow_draft` storage, revisioned in-memory `activity_sync`. Turning learning off in Chrome purges learned data on the Mac (`ConsentPurgeTests`).
  - `swift test`: 132 tests in 26 suites pass; `macos-guard.py --scan core/macos` passes.
- **Remaining for M2/M6:** persist observed transitions and authorised notes folders; Apple Notes / App Intents and live Notion connectors; live Chrome pairing test; workflow clustering and correction loop; Developer ID notarization and pilot.
