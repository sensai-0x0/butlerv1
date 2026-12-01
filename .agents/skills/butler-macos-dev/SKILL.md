---
name: butler-macos-dev
description: >-
  Build, audit, and test the Butler macOS companion app (ButlerCore,
  ButlerMacHost, ButlerBridgeHost), verifying LSUIElement, entitlements,
  zero-startup-TCC guardrails, shared contracts, and butler-bridge readiness.
  Use when implementing or reviewing Swift/macOS code.
---

# Butler macOS Dev

Guides and verifies macOS implementation tasks against `.agents/rules/macos.md`, `plans/macos/`, and `plans/STACK.md`.

## Composed Tools & Relationships
- **Calls:**
  - `.agents/hooks/macos-guard.py --scan` (static guardrail scan for TCC/surveillance/sandbox violations)
  - `butler-contracts` (`check_contracts.py`)
  - `butler-bridge-dev` (`bridge_doctor.py`)
- **Called by:** `butler-verify-gate` (`run_gate.py`).
- **Specs:** [plans/macos/README.md](../../../plans/macos/README.md), [architecture-macos.md](../../../analysis/architecture-macos.md), and [.agents/rules/macos.md](../../rules/macos.md).

## Steps
1. Run the composed macOS verification pipeline:
   ```bash
   python3 .agents/skills/butler-macos-dev/scripts/verify_macos.py
   ```
2. Include Swift test execution when `macos/Package.swift` is present (`--run-tests`):
   ```bash
   python3 .agents/skills/butler-macos-dev/scripts/verify_macos.py --run-tests
   ```
3. Ensure `ButlerCore` never imports `AppKit` or `SwiftUI` so unit tests run deterministically with injected clocks and filesystems.

## Validation
- Exit code `0` confirms macOS guardrails, `Info.plist`/`entitlements` (when present), `butler-contracts`, and `butler-bridge-dev` checks all pass.
