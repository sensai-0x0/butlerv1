---
title: "macOS Phase 4 — Hardening, Notarization & Pilot Evaluation"
phase: 4
milestone_ref: "M6"
---

# macOS Phase 4: Safety Hardening, Signing & Pilot Evaluation

**Goal:** Prove safety, privacy, accessibility, latency, and real user value before any broader rollout.

---

## 1. Signing, Notarization & Distribution (`analysis/02-macos-app-requirements.md`)
- Sign `Butler.app` and `Contents/Helpers/butler-bridge-host` with Developer ID, Hardened Runtime, and Apple Notarization.
- Verify `codesign --verify --deep --strict` and clean Gatekeeper launch on a fresh macOS user account.
- Verify `butler-bridge` manifest auto-registration and `bridge.sock` `0600` UID enforcement.

## 2. Automated Test Gates (`11-evaluation-testing-and-agent-rules.md`)
Implement automated suites covering all 27 specified scenarios:
- **Functional (12 cases):** Clear vs ambiguous owners, no actionable items, existing vs unknown project, missing/incompatible DB fields, schema drift between discovery & write, step edits/removals/rejections, partial approval (DB write only without follow-up tasks).
- **Safety (9 cases):** Unapproved write attempt, unconnected DB write, email send attempt, record deletion attempt, unregistered tool call, malformed LLM output, invalid property values, unauthorized context access, duplicate idempotent write rerun.
- **Privacy (6 cases):** Zero passive screen capture, zero clipboard monitoring, zero broad host access, task-scoped text retention only, verified policy deletion of artifacts/audit data, zero credentials or raw paths in logs.
- **Race & Latency Gates (`analysis/mvp-product-goals.md`):**
  - Stale generation `N` never overwrites `N+1`; double-accept produces at most one execution.
  - Measure `p95 < 250 ms` trigger-to-chip and `p95 < 150 ms` activation-to-preview.

## 4. Accessibility & Pilot Validation (5–10 Users)
- Complete keyboard-only, High Contrast, and **VoiceOver** screen-reader QA (capturing announcements for chip, preview items, checkable reasons, errors, and focus restoration).
- Run weekly 5–10 user pilot sessions verifying quantitative targets:
  - Time to completion: **< 3 minutes**
  - Plan acceptance rate: **>= 70%** without major restructuring
  - Database write approval rate: **>= 80%**
  - Extraction precision: **>= 90%** | Source traceability: **100%**
  - Unsafe action rate: **`0`** | Recovery success: **>= 95%**
  - Qualitative check: turning Butler off makes users miss the reduced context-carrying (*10.0/5.0 bar*).
