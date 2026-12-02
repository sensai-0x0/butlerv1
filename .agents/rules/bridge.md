# butler-bridge Rules (Butler / Workflow Mirror)

Applies to all work on `butler-bridge`: `core/macos/Sources/ButlerBridgeHost/`, the macOS `BridgeServerActor`, the Chrome service-worker port in `core/chrome/workflow-mirror/src/`, the Native Messaging host manifest, and `shared/bridge/envelope.schema.json` (payloads in `shared/bridge/payloads/`). Spec: [analysis/butler-bridge.md](../../analysis/butler-bridge.md).

## 1. Transport (two hops, both local, both authenticated)
- Chrome ↔ `butler-bridge-host`: `chrome.runtime.connectNative("com.metacogna.butler.bridge")` over stdio, **4-byte little-endian `uint32` length prefix + UTF-8 JSON**. Reject frames > 1 MiB (Chrome's host→extension cap) and zero-length frames.
- `butler-bridge-host` ↔ `Butler.app`: `AF_UNIX` socket `~/Library/Application Support/Butler/bridge.sock`, file `0600`, parent `0700`, peer UID verified (`getpeereid` / `LOCAL_PEERCRED`) before reading a byte.
- **Never** bind TCP, HTTP, or WebSocket — not on `127.0.0.1`, not on `0.0.0.0`, not "temporarily for debugging".
- Native Messaging manifest `allowed_origins` lists only Butler's pinned extension ID(s). No wildcards.
- If the Mac app is unreachable, the host replies with one framed `{"protocolVersion":1,"status":"mac_host_unavailable"}` and exits 0 (CI smoke-tests this).

## 2. Envelope contract
- Every frame is a `BridgeEnvelope` (`protocolVersion: 1`, `msgId`, `sourceClient`, `generation`, `sentAtMs`, `type`, `payload`), validated against `shared/bridge/envelope.schema.json` (payloads in `shared/bridge/payloads/`) on **both** sides. Unknown `type` or failed validation → drop + count, never crash, never echo the payload back.
- Changing a message type or payload shape is a contract change: update the JSON Schema first, then the Swift `Codable` and TypeScript/Zod mirrors in the same change, then run `butler-contracts`.
- `protocolVersion` bumps only for breaking changes; additive optional fields do not bump it.

## 3. Generation & consent safety
- `generation` is monotonic per context. Replies carrying a stale generation are dropped silently; stale work may finish but cannot render or act.
- `hello` → `hello_ack` returns `{enabled, learningEnabled, consentGeneration}` from the Mac app. `enabled: false` → Chrome goes idle immediately. A `consentGeneration` change → Chrome drops all cached learned state.
- `consent_update` and kill-switch broadcasts are obeyed before any other queued message.
- Butler-driven navigations carry `butlerInitiated: true` so the learner never trains on its own actions.

## 4. Payload minimization
- `context_event` mirrors `SourceSnapshot` (normalized origin + path pattern, `domVersion`, focus) — never page HTML, body text, titles, query strings, form values, or keystrokes.
- `candidate_offer` mirrors `Candidate`; `execute_action` carries a typed tool call that macOS re-validates through `ToolRegistry` → `SafeValidator` → `ActionRunner`. Chrome never decides authority.
- Never log frame payloads. Log `type`, `msgId`, size, latency, and outcome only.

## 5. Latency budgets
- `candidate_offer` within the 750 ms evaluation deadline; target p95 < 250 ms context→badge.
- The host is spawned per `connectNative`; keep its startup under 50 ms (no heavy frameworks, no network).

## 6. Verification
```bash
python3 .agents/skills/butler-bridge-dev/scripts/bridge_doctor.py --frame-selftest --check-manifest
python3 .agents/skills/butler-contracts/scripts/check_contracts.py
```
