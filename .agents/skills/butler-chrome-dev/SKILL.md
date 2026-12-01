---
name: butler-chrome-dev
description: >-
  Build, audit, and test the Butler Chrome MV3 extension, verifying minimal
  permissions, non-invasive DOM rendering (CSS.highlights), off-keystroke
  scheduling, shared contracts, and butler-bridge readiness. Use when
  implementing or reviewing Chrome extension code or manifest.json.
---

# Butler Chrome Dev

Guides and verifies Chrome MV3 extension changes against `.agents/rules/chrome.md`, `plans/chrome/`, and `plans/STACK.md`.

## Composed Tools & Relationships
- **Calls:**
  - `.agents/hooks/chrome-guard.py --scan` (static MV3 manifest, zero-DOM-wrapper, and off-keystroke audit)
  - `butler-contracts` (`check_contracts.py`)
  - `butler-bridge-dev` (`bridge_doctor.py`)
- **Called by:** `butler-verify-gate` (`run_gate.py`).
- **Specs:** [plans/chrome/README.md](../../../plans/chrome/README.md), [architecture-chrome.md](../../../analysis/architecture-chrome.md), and [.agents/rules/chrome.md](../../rules/chrome.md).

## Steps
1. Run the composed Chrome MV3 verification pipeline:
   ```bash
   python3 .agents/skills/butler-chrome-dev/scripts/verify_chrome.py
   ```
2. Include `bun run build` / `bun run lint` / `bun test` when `workflow-mirror/package.json` or `package.json` is present (`--run-tests`, using `bun` exclusively):
   ```bash
   python3 .agents/skills/butler-chrome-dev/scripts/verify_chrome.py --run-tests
   ```
3. Confirm `manifest.json` requests only baseline MV3 permissions (`activeTab`, `scripting`, `sidePanel`, `contextMenus`, `storage`, `nativeMessaging`) and never injects wrapper DOM nodes into host pages.

## Validation
- Exit code `0` confirms MV3 manifest permissions, `chrome-guard` scan, `butler-contracts`, and `butler-bridge-dev` checks all pass.
