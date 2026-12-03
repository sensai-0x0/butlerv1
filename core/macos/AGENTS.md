# AGENTS.md — `core/macos`

Concise operating instructions and best practices for agents working on the Butler macOS companion app and `butler-bridge` host under `core/macos/`.

Inherits root [AGENTS.md](../../AGENTS.md) and [.agents/rules/macos.md](../../.agents/rules/macos.md).

## 1. Module Boundaries & Stack
- **Language & Build:** Swift 5.10 / 6 + SwiftPM (`macOS 14.0+`), non-sandboxed + Hardened Runtime + Developer ID/Notarization.
- **`ButlerCore` (pure Swift):** Zero `AppKit`, `SwiftUI`, or `SQLite` imports. Inject `Clock` and `FileSystem` protocols so the state machine, rules, DAG planner, and `ToolRegistry` remain deterministically testable headless.
- **`ButlerMacHost` (AppKit + SwiftUI):** `NSStatusItem` (the live enso, `Butler · 1`) opens the Glass & Enso panel (`UI/Glass/`): a transparent `.nonactivatingPanel` window whose glass drops from the menu-bar mark, slides between views, widens for goals and running routines, and fills the screen in Focus, where the Studio's tools (workflow review, Active Reflection, library, activity, settings) live. Navigation, sizing and geometry are pure and tested (`GlassNavigation`, `GlassSizing`, `GlassGeometry`); build controls from `UI/Glass/GlassControls.swift` so motion and type stay consistent.
- **`ButlerIntelligenceHost/Supervisor/`:** `RuntimeSupervisor`, the process layer that keeps the intelligence runtime alive, compatible and current (not the product Supervisor, which owns the metacognitive role). Its own [AGENTS.md](Sources/ButlerIntelligenceHost/Supervisor/AGENTS.md) takes precedence there.
- **`ButlerBridgeHost` (Swift CLI):** Chrome Native Messaging stdio (`stdin`/`stdout`, 4-byte LE length-prefixed JSON) <-> POSIX `AF_UNIX` socket `~/Library/Application Support/Butler/bridge.sock` (`0600`, peer UID verified via `getpeereid`/`LOCAL_PEERCRED`). Never open TCP, HTTP, or WebSocket ports.

## 2. Quiet UX & Zero-Surveillance Guardrails
- **Menu-bar agent:** `LSUIElement = YES` with single-instance enforcement. Never steal keyboard focus on launch, passive context changes, or candidate expiry; `Escape` closes previews without dismissing the suggestion and restores focus to the prior window.
- **Zero startup TCC prompts:** Request no Accessibility, Screen Recording, or Automation permissions on startup.
- **Global hotkeys:** Use Carbon `RegisterEventHotKey` (e.g., `KeyboardShortcuts`)—never global event taps or global event monitors that trigger TCC prompts. The single, guard-enforced exception is the opt-in double-Control monitor in [desktop-popup/](desktop-popup/AGENTS.md) (ADR-0025).
- **No passive capture:** Never poll the pasteboard on timers, capture screens, monitor microphone audio, or log keystrokes. Prefer official APIs, App Intents, `URLSession`, and `NSWorkspace` over Accessibility UI automation (see [.agents/rules/macos.md](../../.agents/rules/macos.md) for forbidden APIs).

## 3. Authority, Tool Safety & Storage
- **Proposal, not instruction:** Validate every LLM output against typed JSON Schemas (`Codable` + schema validator) before building a plan.
- **Pre-call execution gate:** Route all actions through the 6-step `ToolRegistry` gate, `SafeValidator` (canonical `realpath` containment, allow-listed `https:`/localhost URLs), and isolated `ActionRunner`.
- **Database writes:** Always call `database.describe_schema` first, render a field-level diff preview, require explicit human approval, attach a deterministic `idempotency_key`, and save a pre-write rollback snapshot. Never implement email sending, message posting, payments, or record deletion in v1.
- **Local encrypted state & Keychain:** Store workflow state in GRDB + SQLCipher (`~/Library/Application Support/Butler/`, `0700`) via a serialized Swift `actor`. Store secrets and the non-synced `consentGeneration` marker (`kSecAttrSynchronizable = false`) in macOS Keychain; missing consent must fail closed.
- **No self-training & redacted logs:** Stamp Butler-driven navigations/opens with `butlerInitiated = true`. Never write credentials, note text, file paths, or URLs to `os.Logger` or telemetry.

## 4. Verification & Logging
- Before finishing changes, run from repo root:
  - `python3 .agents/hooks/macos-guard.py --scan`
  - `python3 .agents/skills/butler-macos-dev/scripts/verify_macos.py` (add `--run-tests` when `Package.swift` is present)
- Record completed work in [plans/PROGRESS.md](../../plans/PROGRESS.md) and update [plans/STATE.md](../../plans/STATE.md).
