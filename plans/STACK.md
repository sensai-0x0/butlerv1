---
title: "Butler / Workflow Mirror — Technology Stack by Distribution"
sources:
  - "../analysis/02-macos-app-requirements.md"
  - "../analysis/architecture-macos.md"
  - "../analysis/architecture-chrome.md"
  - "../analysis/butler-bridge.md"
  - "./macos/PRD.md"
  - "../core/chrome/PRD.md"
  - "./AGENT-PROMPT.md"
---

# Technology Stack (`STACK.md`) — Core & Per-Distribution Breakdown

This document defines the optimal technology stack for **Butler / Workflow Mirror** across its shared contract layer, core runtimes (`core/macos/` and `core/chrome/`), `butler-bridge`, and **each supported distribution target**.

---

## 1. Shared Contract-First Layer (`shared/`)

| Layer | Optimal Choice | Rationale |
|---|---|---|
| **Schema Source of Truth** | **JSON Schema (Draft 2020-12)** in `shared/schemas/` | Single canonical definition for `TaskEnvelope`, `Workflow`, `WorkflowRun`, `ToolCall`, `LearningSignal`, `PlanStep`, `ToolMetadata`, `BridgeEnvelope`, and `Projects` DB schema. |
| **Validation Gate** | `.agents/skills/butler-contracts/scripts/check_contracts.py` | Verifies Swift `Codable`, TypeScript `Zod`, and sample payloads stay synchronized in CI and pre-commit. |

---

## 2. macOS Companion App Stack (`core/macos/` -> `Butler.app`)

### Core Runtime Stack
| Layer | Optimal Choice | Why | What to Avoid |
|---|---|---|---|
| **Language & Build** | **Swift 5.10 / 6** + **SwiftPM** + Xcode app target (`macOS 14.0+`, Universal `arm64` + `x86_64`) | Native latency (`<250ms`), Swift Concurrency (`actor` serialization), zero runtime bloat. | Electron, Tauri, or Python/Node desktop wrappers. |
| **Module Split** | `ButlerCore` (pure Swift) + `ButlerMacHost` (AppKit/SwiftUI) + `ButlerBridgeHost` (CLI) | Hexagonal isolation; `ButlerCore` runs deterministic tests with injected `ClockPort` & `FileSystemPort`. | Importing `AppKit`/`SwiftUI`/`SQLite` inside `ButlerCore`. |
| **UI & Menu Bar** | **AppKit** (`NSStatusItem`, `.nonactivatingPanel` `NSPanel`) + **SwiftUI** hosted views | Exact control over focus non-theft and `Escape` focus restoration alongside rapid SwiftUI forms/diff tables. | Pure `MenuBarExtra` alone or floating always-on-top webviews. |
| **Global Hotkey** | Carbon `RegisterEventHotKey` (e.g., `KeyboardShortcuts`) | Registers global capture shortcuts **with zero Accessibility TCC prompt**. | `CGEvent.tapCreate` / `NSEvent.addGlobalMonitorForEvents`. |
| **Encrypted Store** | **GRDB.swift + CryptoKit AES-256-GCM** (optional SQLCipher upgrade; `~/Library/Application Support/Butler/butler.sqlite`, `0700`) | Encrypted payloads at rest via Keychain-backed AES-256-GCM keys, WAL performance, serialized Swift `actor` access. | Plaintext JSON task dumps or unencrypted stores. |
| **Secrets & Consent** | **macOS Keychain** (`Security.framework`, `kSecAttrSynchronizable = false`) | Hardware-backed secrets + non-synced `consentGeneration` marker that fails closed. | `.env` files, `UserDefaults` for secrets, or iCloud-synced consent flags. |
| **Integrations & Logs** | `URLSession`, **AppIntents / Shortcuts**, `NSWorkspace`, redacted **`os.Logger`** | Typed official APIs; zero raw paths, URLs, notes, or tokens in logs. | `AXUIElement` scraping or `NSPasteboard` polling. |
| **Testing** | **Swift Testing / XCTest** | Deterministic unit, safety, privacy, and TOCTOU race tests. | Live-UI-only manual checks. |

### Stack by macOS Distribution Target

| Distribution Target | Packaging & Signing Stack | Update & Bridge Mechanism | Status |
|---|---|---|---|
| **1. Direct Download (`.dmg` / `.zip` — Primary MVP & Prod)** | **Non-Sandboxed + Hardened Runtime** + **Developer ID Application** + **Apple Notarization (`notarytool` + `stapler`)** + **Sparkle 2** (EdDSA-signed appcast updates) | `Butler.app` bundles `Contents/Helpers/butler-bridge-host`; first-run helper writes `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.metacogna.butler.bridge.json` and opens `0600` `bridge.sock`. | **Primary (MVP & Production)** |
| **2. Enterprise / Managed (`.pkg` MDM)** | **Developer ID Installer (`productbuild`)** + Notarized `.pkg` + MDM `.mobileconfig` defaults (connector allowlists, telemetry off) | Installs `Butler.app` into `/Applications/` and system-wide Native Messaging manifest into `/Library/Google/Chrome/NativeMessagingHosts/` so managed Chrome profiles connect immediately. | **Post-MVP / Enterprise** |
| **3. Mac App Store (Sandboxed)** | App Sandbox (`com.apple.security.app-sandbox`) | **Incompatible with MVP architecture:** App Sandbox blocks `butler-bridge-host` <-> external `bridge.sock` IPC and unrestricted user-selected Notes/workspace flows without persistent security-scoped bookmark friction. | **Explicitly Deferred / Excluded for v1** |

---

## 3. Chrome Extension Stack (`core/chrome/` -> MV3 Bundle)

### Core Runtime Stack
| Layer | Optimal Choice | Why | What to Avoid |
|---|---|---|---|
| **Language & Runtime** | **TypeScript (`strict: true`, `~5.8`)** + **Chrome Manifest V3** | Strict contract safety; baseline perms only (`activeTab`, `scripting`, `sidePanel`, `contextMenus`, `storage`, `nativeMessaging`). | Plain JS in MVP/PROD; MV2; forbidden perms (`tabs`, `cookies`, `webRequest`, `clipboardRead`, `<all_urls>`). |
| **Bundler & Package Mgr** | **Vite 6** + **Bun only** (with `wxt` / multi-entry strict CSP, zero `eval`; never `npm`/`yarn`/`pnpm`) | Deterministic `dist/` (`background.js`, `content.js`, `popup.html`, `sidepanel.html`) and fast `bun.lock` installs. | `npm`, `yarn`, `pnpm`, `eval`, `new Function`, or remote-loaded scripts. |
| **UI Framework** | **React 19** + **Tailwind CSS v4** + **Radix UI** + **Zustand** | Fast Side Panel/Popup UI (`< 150 ms p95` open target) with accessible Radix primitives, DAG step editing, and field-level diffs. | Heavy runtime CSS-in-JS or mounting UI frameworks inside host pages. |
| **DOM & Scheduling** | Isolated content script (`ISOLATED`) + **`CSS.highlights`** + `Range` + debounced **`requestIdleCallback`** | Zero wrapper DOM nodes (`<span>`/`<mark>`); zero keystroke/IME lag; fail-closed W3C anchors. | Synchronous `keydown`/`input`/`selectionchange` triggers or wrapper DOM mutations. |
| **Validation & QA** | **Zod** + **Vitest** + **Playwright** (unpacked MV3 Chromium) + **`axe-core`** | Validates `BridgeEnvelope`s; automates 7-case smoke test, SW wake/sleep, and WCAG 2.2 (`1.4.13`, `2.5.8` `>=24x24` px). | Untested message passing or manual-only A11y checks. |

### Stack by Chrome Distribution Target

| Distribution Target | Packaging & Identity Stack | Bridge Pairing & Update Mechanism | Status |
|---|---|---|---|
| **1. Local Unpacked / Pilot (`dist/` ZIP)** | Vite production build with **pinned `"key"` in dev `manifest.json`** | Pinned `"key"` keeps the unpacked extension ID stable so `com.metacogna.butler.bridge.json` `allowed_origins` works reliably across pilot machines. | **Primary (`[PROTO]` & Internal Pilot)** |
| **2. Chrome Web Store (Unlisted Pilot -> Public)** | Clean MV3 `.zip` (strip dev `"key"`, zero `eval`, minimal baseline perms + `optional_host_permissions`, single-purpose CWS compliance) | CWS assigns permanent extension ID; `Butler.app` registers that exact ID in `allowed_origins`. Chrome auto-updates extension independently of macOS app. | **Primary (`[MVP]` Pilot & Production)** |
| **3. Enterprise Policy (`CRX` + MDM)** | Signed `.crx` (self-hosted update manifest XML or private CWS) + Chrome `ExtensionInstallForcelist` policy | Paired with MDM-installed `/Library/Google/Chrome/NativeMessagingHosts/com.metacogna.butler.bridge.json` for zero-touch rollout. | **Post-MVP / Enterprise** |

---

## 4. `butler-bridge` Stack (macOS <-> Chrome IPC)

| Component | Optimal Choice | Rationale |
|---|---|---|
| **Helper Binary** | **Swift CLI (`ButlerBridgeHost`)** embedded at `Butler.app/Contents/Helpers/butler-bridge-host` | Universal binary (`arm64` + `x86_64`), `< 5 ms` spawn, zero external runtime dependencies (no Node/Python required on user machine). |
| **Browser Channel** | `chrome.runtime.connectNative("com.metacogna.butler.bridge")` (4-byte LE `uint32` length-prefixed JSON stdio) | Chrome-enforced `allowed_origins` verification; zero open TCP/HTTP/WebSocket ports. |
| **Desktop IPC** | POSIX **`AF_UNIX` socket** at `~/Library/Application Support/Butler/bridge.sock` (`0600`, UID verified via `getpeereid` / `LOCAL_PEERCRED`) | Connects ephemeral stdio helper processes to the single long-lived `Butler.app` `BridgeServerActor`. |

---

## 5. Optional IDE Wedge Distribution Stack (`[PROTO]` / `[MVP]`)

| Target | Stack & Distribution | Notes |
|---|---|---|
| **VS Code Extension** | TypeScript + VS Code Extension Host API + `vsce` local **`.vsix`** (pinned minimum VS Code engine; separate Cursor smoke check) | Preserved for optional isolated `Open related test` / `Open usual next file` validation outside the main macOS + Chrome PoC. |

---

## 6. Target Repository Layout

```text
butler/
├── core/
│   ├── macos/                  # SwiftPM workspace + Butler.app Xcode project
│   │   ├── Sources/
│   │   │   ├── ButlerCore/     # Pure Swift state machine, rules, DAG planner, ToolRegistry
│   │   │   ├── ButlerMacHost/  # AppKit/SwiftUI UI, Keychain, GRDB/SQLCipher, ActionRunner
│   │   │   └── ButlerBridgeHost/ # Native Messaging stdio <-> bridge.sock CLI shim
│   │   └── Tests/
│   └── chrome/                 # TypeScript + Vite MV3 extension (includes core/chrome/PRD.md)
│       ├── AGENT-BRIEF.md      # Chrome architecture brief
│       └── workflow-mirror/    # React 19 + Vite 6 + Tailwind v4 + Zod + WXT project
│           ├── src/
│           │   ├── contracts/  # Zod mirrors of shared/schemas/
│           │   ├── background/ # Service Worker: TabContextAdapter, SessionController, BridgeClient
│           │   ├── content/    # Isolated-world W3C anchor + CSS.highlights (zero DOM wrappers)
│           │   ├── connectors/ # Typed Notion/Linear/etc. adapters
│           │   └── ui/         # Popup + Side Panel (React 19)
│           ├── manifest.json
│           └── tests/
├── shared/                     # Canonical JSON Schemas (TaskEnvelope, BridgeEnvelope, ToolMetadata)
├── plans/                      # ROADMAP.md, STACK.md, MILESTONES.md, macos/PRD.md, workflow-mirror/
└── .agents/                    # Separated macOS/Chrome rules, hooks.json, and composable skills
```
