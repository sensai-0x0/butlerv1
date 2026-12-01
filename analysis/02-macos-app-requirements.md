---
title: "2. What's Required for a macOS Application to Start"
source_docs:
  - "../docs/processed/butler-architecture-guide.md"
  - "../docs/processed/butler-ux-build-report-from-one-suggestion-to-a-production-system.md"
  - "../docs/processed/butler-your-work-one-step-ahead.md"
note: "docs/processed defines Butler's runtime, UX, privacy, and authority contracts in VS Code; this document maps those product invariants to macOS platform prerequisites required to bootstrap a native Butler macOS host."
---

# 2. What's Required for a macOS Application to Start

> **Scope Note:** The `docs/processed` files specify a desktop VS Code extension for the initial MVP and intentionally exclude a cross-app floating assistant widget from the first test. However, expanding Butler into a **macOS host application** (to coordinate desktop context, host local rules/learning, and connect with Chrome/VS Code via `butler-bridge`) requires satisfying both **macOS platform prerequisites** and **Butler's core product invariants**.

---

## 1. Butler Product Invariants That Shape the macOS Startup Architecture

Before writing macOS boilerplate, four rules from `docs/processed` dictate *how* the macOS app must behave at launch:

1. **Quiet Presence, Zero Focus Theft:**
   - Do not launch a modal window or floating cross-app widget that grabs keyboard focus.
   - Start as a **menu bar / status item utility** (`LSUIElement = YES`, `NSStatusItem` or SwiftUI `MenuBarExtra`) mirroring VS Code's `Butler · 1` status chip—silent at `0`, revealing a compact indicator when a valid candidate exists.
2. **Global Kill Switch & Default-Off Learning:**
   - Must read local consent state on startup *before* arming any context observer or transition sampler.
   - If the kill switch (`butler.enabled`) is off, or if the non-synced local consent marker is missing, fail closed: zero observation, zero profile writes, and purge stale stored profiles.
3. **Authority Isolation:**
   - Context listeners only produce snapshots; the recommender only proposes candidates; a dedicated **Action Runner** is the sole component permitted to execute bounded effects (e.g., activating a file/app/URL after revalidation).
4. **Local-First, Path-Safe Storage:**
   - No cloud account, no background telemetry server, and no logging of file paths, page URLs, source text, or keystrokes.

---

## 2. macOS Engineering & Build Prerequisites

To compile, launch, and communicate reliably on macOS:

1. **Tooling & Project Layout:**
   - **Xcode + Swift / SwiftUI + AppKit** (`macOS 14+` or `13+` deployment target depending on `MenuBarExtra` vs `NSStatusItem` + `NSPanel` needs).
   - Modular Swift Package structure mirroring [butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md):
     - `ButlerCore` (pure Swift, platform-independent state machine, snapshot/candidate contracts, rules, threshold math, unit-testable with fake clock).
     - `ButlerMacHost` (AppKit/SwiftUI menu bar UI, `NSWorkspace` observer, file/URL safe validator, action runner, local store).
     - `ButlerBridgeHost` (IPC server + Native Messaging helper binary).
2. **App Lifecycle & Agent Mode (`Info.plist`):**
   - Set `LSUIElement` (`Application is agent (UIElement)`) = `YES` so Butler runs cleanly in the menu bar without cluttering the Dock or stealing app focus on launch.
   - Single-instance enforcement (`NSRunningApplication` check on startup) so launching via Login Items or a bridge trigger never spawns duplicate controllers/stores.
   - Optional Login Item registration (`SMAppService.mainApp` on macOS 13+)—explicitly opt-in, never forced.

---

## 3. Code Signing, Sandboxing & Distribution Decisions

This is the single most consequential startup decision on macOS because **App Sandbox restricts local IPC and cross-app observation**:

| Requirement | Sandboxed (Mac App Store) | Non-Sandboxed + Hardened Runtime + Notarized (Direct `.dmg`/`.zip`) |
|---|---|---|
| **Chrome Native Messaging** | Blocked/severely constrained (Chrome spawns external helper binary and talks over stdio; sandboxed apps cannot easily share arbitrary Unix sockets outside App Groups). | **Works cleanly:** Helper binary lives inside `Butler.app/Contents/Helpers/butler-bridge-host` and connects to the main app via a user-owned Unix domain socket in `~/Library/Application Support/Butler/`. |
| **Opening arbitrary local workspace files** | Requires user-selected `NSOpenPanel` + security-scoped bookmarks for every folder. | Standard POSIX/user-permission access (still restricted by Butler's own explicit workspace allowlist & containment checks). |
| **AppleEvents / Window inspection** | Restricted by sandbox entitlements. | Governed cleanly by user-approved TCC prompts only if/when needed. |

**Recommendation to start:** Build **non-sandboxed with Hardened Runtime, Developer ID signing, and Apple Notarization** (essential for Gatekeeper acceptance on macOS). Keep Butler's own internal `SafeValidator` strict even without the App Sandbox.

---

## 4. macOS Privacy & TCC Permissions (Minimalist, Staged)

Consistent with Butler's *"ask for more trust only after delivering more value"* rule:

1. **Required at MVP Start: None (Zero intrusive TCC prompts at first launch).**
   - `NSWorkspace.shared.didActivateApplicationNotification` (knowing the frontmost app bundle ID) and `butler-bridge` stdio/Unix socket messages from the Chrome extension do **not** require Accessibility or Screen Recording permissions.
   - Opening explicit, allowlisted workspace files or URLs via `NSWorkspace.shared.open(...)` does not require Accessibility permissions.
2. **Explicitly Deferred (Do NOT request on startup):**
   - **Accessibility (`AXIsProcessTrusted`):** Only ever needed in later generations if Butler inspects window titles/UI elements in apps without an extension/plugin. Requesting it at MVP launch undermines user trust and violates Butler's minimal-observation principle.
   - **Automation (`NSAppleEventsUsageDescription`):** Only needed if Butler later drives scriptable desktop apps without native plugins.
   - **Full Disk Access / Screen Recording:** Never required; avoid entirely.

---

## 5. Local Persistence & Consent Infrastructure

To match the persistence and deletion semantics in [butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md):

1. **Application Support Directory:**
   - `~/Library/Application Support/Butler/` (created with `0700` permissions) for versioned, schema-validated JSON/SQLite profile stores partitioned by workspace/context root ID.
2. **Non-Synced Local Consent Marker:**
   - Store the learning opt-in flag and monotonic **consent generation** locally (e.g., `UserDefaults` / local Keychain item with `kSecAttrSynchronizable = false`, or a dedicated local marker file excluded from iCloud/Time Machine sync if needed) so toggling learning off immediately invalidates and purges stale profiles.
3. **Serialized Store Queue:**
   - Use a single Swift `actor` or serial `DispatchQueue` for profile reads/writes/purges so rapid context switches or disabling learning mid-write never corrupts or resurrects deleted data.

---

## 6. Bridge Registration Prerequisite (So Chrome Can Find macOS Butler)

Before Chrome can connect to the macOS app via `butler-bridge`, the macOS app's first-run setup (or installer) must:
1. Bundle a lightweight CLI shim (`Butler.app/Contents/Helpers/butler-bridge-host`) signed with the same team ID.
2. Write the Chrome Native Messaging host manifest to:
   `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/com.metacogna.butler.bridge.json`
   (with `path` pointing to the helper binary and `allowed_origins` pinned strictly to the Butler Chrome extension ID).
3. Start the macOS app's local IPC listener (`~/Library/Application Support/Butler/bridge.sock`, `0600` permissions) ready to accept authenticated bridge sessions.

---

## 7. Startup Verification Checklist ("Ready to Run")

- [ ] App launches silently as a menu bar item (`Butler`) with zero focus theft and no Dock icon.
- [ ] Pressing global/local show-suggestion trigger opens a keyboard-navigable, non-intrusive preview (`Esc` restores previous app/caret focus cleanly).
- [ ] Learning defaults to **OFF**; zero profile files exist on disk prior to explicit opt-in.
- [ ] `butler-bridge` Native Messaging manifest resolves cleanly when tested from Chrome (`chrome.runtime.connectNative`).
- [ ] Hardened Runtime + Developer ID signature verified (`codesign --verify --deep --strict`).
