---
name: butler-bridge-dev
description: >-
  Diagnose, register, and test butler-bridge (Chrome Native Messaging stdio shim
  and 0600 UID-verified bridge.sock IPC between Chrome MV3 and macOS Butler).
  Use when setting up Native Messaging manifests, testing length-prefixed framing,
  or debugging Chrome-to-macOS bridge connectivity.
---

# Butler Bridge Dev (`butler-bridge`)

Verifies the Chrome Native Messaging host manifest, Unix domain socket permissions, and 4-byte little-endian `uint32` JSON framing between Chrome MV3 and `Butler.app`.

## Composed Tools & Relationships
- **Calls:** `butler-contracts` (`check_contracts.py`) to validate `BridgeEnvelope` frames.
- **Called by:** `butler-macos-dev`, `butler-chrome-dev`, `butler-verify-gate`.
- **Architecture spec:** [butler-bridge.md](../../../analysis/butler-bridge.md).

## Steps
1. Check Chrome Native Messaging manifest, helper path, `~/Library/Application Support/Butler` (`0700`), and `bridge.sock` (`0600`) readiness:
   ```bash
   python3 .agents/skills/butler-bridge-dev/scripts/bridge_doctor.py --check-manifest
   ```
2. Test 4-byte LE length-prefixed stdio framing and validate a sample `BridgeEnvelope` round-trip via `butler-contracts`:
   ```bash
   python3 .agents/skills/butler-bridge-dev/scripts/bridge_doctor.py --frame-selftest
   ```
3. To test a live `butler-bridge-host` binary or `bridge.sock` directly:
   ```bash
   python3 .agents/skills/butler-bridge-dev/scripts/bridge_doctor.py --ping-host /path/to/butler-bridge-host
   ```

## Validation
- Exit code `0` confirms framing, manifest schema (when installed), and `BridgeEnvelope` contract compliance.
