# macOS Companion Rules (Butler / Workflow Mirror)

Applies to all work under `macos/`, `ButlerCore`, `ButlerMacHost`, `ButlerBridgeHost`, Swift targets, `Info.plist`, and entitlements.

## 1. Quiet Presence & Focus Discipline
- Run as a menu-bar agent app (`LSUIElement = YES`) with single-instance enforcement.
- Never steal keyboard focus on launch, passive context changes, or candidate expiry.
- Use `NSPanel` with `.nonactivatingPanel` for passive cues; when explicitly opened (`Butler · 1` or global shortcut), `Escape` must close the preview without dismissing the suggestion and restore focus to the prior window.
- Register global hotkeys using Carbon `RegisterEventHotKey` (or `KeyboardShortcuts`)—**never** `CGEvent.tapCreate`, which triggers invasive Accessibility/Input Monitoring TCC prompts.
- One exception (ADR-0025): the opt-in double-Control gesture for the Butler bar may use a `.flagsChanged`-only global monitor, in `core/macos/desktop-popup/Sources/ButlerQuickBar/Hotkey/DoubleControlMonitor.swift` only, and only while Accessibility is already granted. `macos-guard.py` enforces the path and the mask. See `core/macos/desktop-popup/AGENTS.md`.

## 2. Zero Startup TCC Prompts & Surveillance Prohibition
- Request **zero** TCC permissions (Accessibility, Screen Recording, Automation) at startup.
- **Forbidden:** Continuous clipboard polling (`NSPasteboard` timers), screen recording (`SCStream`, `CGWindowListCreateImage`, `CGDisplayStream`), passive microphone capture (`AVAudioEngine`, `AVCaptureSession`), and background keystroke monitoring.
- Prefer official APIs, App Intents, Shortcuts, `URLSession`, and `NSWorkspace` over `AXUIElement` UI automation.

## 3. Authority Isolation & Safe Execution
- Keep `ButlerCore` pure Swift (zero AppKit/UIKit/SQLite imports) so state machine, rules, and DAG planner remain testable with injected `Clock` and `FileSystem` protocols.
- Recommenders and LLM adapters only produce **proposals**; validate every LLM output against typed JSON schemas before constructing plans.
- Route all execution through the 6-step `ToolRegistry` pre-call gate + `SafeValidator` (canonical `realpath` containment, allow-listed `https:`/localhost URLs) + isolated `ActionRunner`.
- For Notion-style database writes: always call `database.describe_schema` first, show a field-level diff preview, require explicit approval, attach a deterministic `idempotency_key`, and store a pre-write rollback snapshot.
- Never implement email sending, message posting, payments, or record deletion in v1.

## 4. Storage, Keychain, Bridge & Redaction
- Store encrypted workflow state in GRDB + SQLCipher (`~/Library/Application Support/Butler/`, `0700`) via a serialized Swift `actor`.
- Store OAuth tokens, API keys, and the non-synced `consentGeneration` marker (`kSecAttrSynchronizable = false`) in **macOS Keychain**. Missing consent marker must fail closed.
- Use **non-sandboxed + Hardened Runtime + Developer ID + Notarization** so `butler-bridge-host` communicates over `~/Library/Application Support/Butler/bridge.sock` (`0600`, peer UID verified via `getpeereid`/`LOCAL_PEERCRED`). Never bind an unauthenticated TCP/HTTP/WebSocket port for `butler-bridge`.
- Stamp all Butler-initiated opens/navigations with `butlerInitiated = true` so the learner never self-trains.
- Never log raw credentials, note text, file paths, or URLs in `os.Logger` or telemetry.
