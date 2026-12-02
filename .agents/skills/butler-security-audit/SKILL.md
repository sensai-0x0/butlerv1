---
name: butler-security-audit
description: >-
  Run Butler's composed security and privacy sweep — macOS/Chrome guardrails,
  secret and forbidden-file scan of tracked files, intelligence-store leakage,
  and hook wiring — then a manual review of authority, IPC, capture, and
  storage changes. Use before any commit touching the bridge, permissions,
  connectors, credentials, storage, hooks, or engineering-intelligence.
---

# Butler Security Audit

## Composed Tools & Relationships
- **Calls:** `.agents/hooks/macos-guard.py --scan`, `.agents/hooks/chrome-guard.py --scan`, and the `engineering-intelligence` redaction patterns. The scanner and the write-time hook share one definition of "secret".
- **Complements:** `butler-verify-gate` (contracts, builds, governance). This skill covers security only.
- **Agent:** `.claude/agents/security-reviewer.md` for the manual pass.

## Steps
1. Automated sweep:
   ```bash
   python3 .agents/skills/butler-security-audit/scripts/security_audit.py
   python3 .agents/skills/butler-security-audit/scripts/security_audit.py --json   # for CI / reports
   ```
2. Manual review of the diff (`git diff develop...HEAD`) against `.claude/rules/security.md`:
   - **Authority:** every effect goes through `ToolRegistry` → `SafeValidator` → `ActionRunner` with approval for writes.
   - **IPC:** no TCP or HTTP listener or `localhost` call; `bridge.sock` is `0600` with a peer-UID check; frames are bounded and schema-validated.
   - **Capture:** no passive text, keystroke, clipboard, screen, or microphone capture; MV3 permissions stay on the allow-list.
   - **Logs and telemetry:** no credentials, content, paths, or URLs with queries.
   - **Memory:** hooks capture metadata only; agents can't approve knowledge.
3. Report findings as `CRITICAL | HIGH | MEDIUM | LOW` with `file:line` and a fix. CRITICAL or HIGH blocks the commit. Rotate any secret that may have been exposed.

## Validation
- Exit code `0` and `"ok": true` mean no guardrail violation, tracked secret, forbidden file, or broken hook wiring was found.
