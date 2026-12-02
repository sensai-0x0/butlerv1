# butler-bridge protocol

The contract between the Chrome extension and Butler for Mac. This folder is the source of truth; the Zod schemas in `core/chrome/workflow-mirror/src/contracts/bridge.ts` and the Swift types in `core/macos/Sources/ButlerCore/Contracts/` mirror it, and conformance tests on both sides prove they agree.

| File | What it is |
|---|---|
| `envelope.schema.json` | The frame every message travels in. |
| `messages.json` | Catalogue of message types: who sends each, its payload schema, and the expected reply. |
| `payloads/*.schema.json` | One JSON Schema per typed payload. All are closed (`additionalProperties: false`). |
| `fixtures/valid/`, `fixtures/invalid/` | Golden envelopes. Every implementation must accept each valid fixture and reject each invalid one. |

## Transport

```
Chrome service worker ── connectNative("com.metacogna.butler.bridge")
   │  Native Messaging stdio: 4-byte little-endian length, then UTF-8 JSON. Max 1 MiB per frame.
   ▼
butler-bridge-host   (Butler.app/Contents/Helpers; Chrome starts one per connection; relays frames unchanged)
   ▼
~/Library/Application Support/Butler/bridge.sock   (AF_UNIX, mode 0600, same-UID peers only)
   ▼
BridgeServerActor    (inside Butler.app; validates, applies, replies, and pushes)
```

No TCP, HTTP or WebSocket port is ever opened. The Native Messaging manifest pins `allowed_origins` to the extension's ID.

## Envelope

| Field | Rule |
|---|---|
| `protocolVersion` | Always `1`. Anything else is dropped. |
| `msgId` | Unique per message. |
| `sourceClient` | `chrome`, `vscode` or `macos`. Chrome drops any inbound frame not from `macos`. |
| `generation` | The Mac's controller generation. Chrome adopts it from `hello_ack`. |
| `sentAtMs` | Sender's clock, milliseconds. |
| `type` | One of the catalogue's types. |
| `butlerInitiated` | Set on anything Butler itself caused, so it is never learned from. |
| `payload` | An object. Typed messages must match their payload schema exactly. |

## Messages

| Type | From | Payload | Reply |
|---|---|---|---|
| `hello` | Chrome | none | `hello_ack` |
| `hello_ack` | Mac | `consent` | none |
| `consent_update` | either | `consent` (partial) | none |
| `activity_sync` | Chrome | `activity-sync` | none |
| `workflow_saved` | Chrome | `workflow-saved` | `workflow_ack` |
| `workflow_ack` | Mac | `workflow-ack` | none |
| `context_event`, `candidate_offer`, `candidate_clear`, `preview_decision`, `execute_action`, `action_result` | see `messages.json` | untyped (legacy) | see `messages.json` |

## Rules both sides follow

1. **The Mac owns consent.** `enabled`, `learningEnabled` and `consentGeneration` are decided on the Mac. Chrome mirrors them from `hello_ack` and from any pushed `consent_update`; a change Chrome makes is sent as `consent_update`, and the Mac's next push wins. A new `consentGeneration`, or learning turning off, means Chrome discards everything it learned.
2. **The Mac can push.** It keeps a registry of connected clients and broadcasts `consent_update` whenever the user changes consent on the Mac. All writes to a connection go through the actor, so a reply and a push never interleave.
3. **Activity is a snapshot, latest wins.** `activity_sync` carries a `revision` that increases within one Chrome session. The Mac ignores anything not newer than what it has, resets on `hello`, and keeps activity in memory only. Chrome debounces it (400 ms) and sends no runs while paused.
4. **Saved workflows are an outbox.** Chrome keeps each draft with `syncedAtMs: null` until a `workflow_ack` with `status: "saved"` arrives, and resends unsynced drafts on every connect. The Mac stores each as `wf_chrome_<draftId>`, so a resend is an idempotent upsert.
5. **Names, never addresses.** Payloads carry site display names ("GitHub"), readable places ("GitHub pull request") and workflow names. Never URLs, paths with identifiers, page text, or keystrokes. Closed schemas make a smuggled field a hard rejection on both sides, not a silent drop (see `fixtures/invalid/activity-sync-url-smuggled.json`).
6. **Reject, don't repair.** A malformed payload is refused whole and logged without its contents. A consent change is never applied in part.

## Untyped legacy messages

`context_event`, `candidate_offer`, `candidate_clear`, `preview_decision`, `execute_action` and `action_result` predate this folder and still carry free-form payloads. Typing them is tracked in [`docs/engineering-intelligence/operations/bridge-status.md`](../../docs/engineering-intelligence/operations/bridge-status.md).

## Changing the protocol

1. Add or change the payload schema in `payloads/` and the entry in `messages.json`. A new type also goes in the `type` enum of `envelope.schema.json` and in `.agents/skills/butler-contracts/resources/canonical-schemas.json`.
2. Add at least one valid and one invalid fixture.
3. Mirror it in Zod (`src/contracts/bridge.ts`, `PAYLOAD_SCHEMAS`) and in Swift (`BridgePayloads.swift`, conforming to `StrictBridgePayload`, plus `BridgeEnvelope.MessageType`).
4. Run both conformance suites and the contract checker:

```sh
cd core/chrome/workflow-mirror && bunx vitest run src/contracts/bridge.conformance.test.ts
cd core/macos && swift test --filter BridgeConformance
python3 .agents/skills/butler-contracts/scripts/check_contracts.py
```

A breaking change (removing a field, narrowing a type, changing meaning) needs `protocolVersion: 2` and an ADR in `docs/engineering-intelligence/adr/`.
