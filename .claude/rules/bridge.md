---
paths:
  - "shared/bridge/**"
  - "core/macos/Sources/ButlerBridgeHost/**"
---

# butler-bridge

Before changing the protocol, read `.agents/rules/bridge.md` and `shared/bridge/README.md`. Never miss:
- Native Messaging over stdio, then a `0600` UID-verified `AF_UNIX` socket. Never bind TCP, HTTP or WebSocket, not even for debugging.
- Every frame is a `BridgeEnvelope` validated against `shared/bridge/`; unknown fields are rejected, not stripped.
- A message change is a contract change: JSON Schema first, then the Swift and Zod mirrors and fixtures in the same change, then `butler-contracts`.
