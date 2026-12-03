---
paths:
  - "core/macos/**"
---

# macOS companion (Butler.app)

Before changing anything here, read `.agents/rules/macos.md` and `core/macos/AGENTS.md`. Never miss:
- Quiet presence: never steal focus, and request no TCC permission at startup.
- No surveillance APIs: no screen or microphone capture, clipboard polling or global event taps (the one exception is in ADR-0025).
- Every effect goes through `ToolRegistry` → `SafeValidator` → `ActionRunner`, with approval for writes.
- Secrets live in the Keychain only. Verify with `python3 .agents/skills/butler-macos-dev/scripts/verify_macos.py --run-tests`.
