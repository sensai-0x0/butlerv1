# Butler — macOS Application State (`core/macos/`)

- **Last Updated:** `2026-12-02T02:06:00+10:30`
- **Active Phase:** `Phase 1 (M1)` complete in code (`Phase 2 / M2` local vertical & bridge server implemented; live Apple Notes / Notion API / Developer ID notarization pending).
- **Implemented Modules:**
  - `ButlerCore`: `Models.swift`, `JSONValue.swift`, `Ports.swift`, `Controller.swift`, `ToolRegistry.swift`, `WorkflowPlanner.swift` (pure Swift).
  - `ButlerMacHost`: `KeychainService.swift`, `SafeValidator.swift` (`ActionRunner`), `EncryptedStore.swift` (GRDB + CryptoKit AES-256-GCM), `Connectors.swift` (`MockLLMClient`, `GeminiLLMClient`, `LocalMarkdownNotesConnector`, `LocalProjectsDatabaseConnector`), `BridgeServerActor.swift`, `CarbonHotkeyManager.swift`, `ButlerAppDelegate.swift`, `ButlerConsoleView.swift`.
  - `ButlerBridgeHost`: `main.swift` (`butler-bridge-host` stdio <-> `bridge.sock`).
- **Remaining for M1/M2 Sign-off:** Developer ID + Hardened Runtime signing (`--options runtime`) & notarization; standalone `llm.summarize`/`llm.critique_draft`/`llm.map_fields` + Apple Notes/live Notion API connectors; Native Messaging manifest install once Chrome extension ID is pinned.
