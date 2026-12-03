# butler-bridge protocol

The contract between the Chrome extension and Butler for Mac. This folder is the source of truth. The Zod schemas in `core/chrome/workflow-mirror/src/contracts/bridge.ts` and the Swift types in `core/macos/Sources/ButlerCore/Contracts/` (`BridgePayload.swift`, `BridgePayloads.swift`, `WorkflowDraft.swift`) mirror it, and both apps' test suites load the same fixtures to prove they agree.

| Path | What it is |
|---|---|
| `envelope.schema.json` | The frame every message travels in, with the `type` enum. Its `$id` is location-independent, so `$ref`s resolve by URL. |
| `payloads/<Type>.schema.json` | One closed JSON Schema per message type (`additionalProperties: false`). |
| `fixtures/valid/` | One envelope per message type. Must parse on both sides; Swift must re-encode it to identical JSON. |
| `fixtures/invalid/` | Envelope-level violations. Both Zod and Swift reject every one. |
| `fixtures/invalid-payload/` | `<type>_missing_field` (when the type has a required field), `<type>_wrong_type`, `<type>_extra_field` per type. The envelope schema, Zod and Swift all reject every one. |
| `fixtures/workflow-draft*/` | Payload-only `valid/` and `invalid/` sets for `workflow_draft` and `workflow_draft_ack` (step limits, nullable `path`, ack reason rules). |
| `identity.json` | The extension's pinned public key and ID, used by the Native Messaging manifest. |

## Transport

```
Chrome service worker ── connectNative("com.metacogna.butler.bridge")
   │  Native Messaging stdio: 4-byte little-endian length, then UTF-8 JSON. Max 1 MiB per frame.
   ▼
butler-bridge-host   (Butler.app/Contents/Helpers; one per connection; relays frames, emits host_status)
   ▼
~/Library/Application Support/Butler/bridge.sock   (AF_UNIX, mode 0600, same-UID peers only)
   ▼
BridgeServerActor    (inside Butler.app; validates, applies, replies, and pushes)
```

No TCP, HTTP or WebSocket port is ever opened. Butler for Mac writes the Native Messaging manifest for every installed Chromium browser at launch, pinned to the extension ID in `identity.json`.

## Messages

| Type | From | Purpose | Reply |
|---|---|---|---|
| `hello` | Chrome | Open a session; carries the client kind | `hello_ack` (or an unsupported-version ack) |
| `hello_ack` | Mac | Consent the Mac owns, supported versions | none |
| `consent_update` | either | Partial consent change; the Mac also pushes it unprompted | none |
| `context_event` | Chrome | Structural place on a granted site (learning on only) | `candidate_offer` or `candidate_clear` |
| `candidate_offer`, `candidate_clear` | Mac | One suggestion at a time, generation-gated | none |
| `preview_decision`, `execute_action` | Chrome | Open or dismiss the offered suggestion | `action_result` |
| `action_result` | Mac | Outcome, stamped `butlerInitiated` | none |
| `host_status` | bridge host | The Mac app isn't reachable | none |
| `workflow_draft` | Chrome | A recording the user saved | `workflow_draft_ack` |
| `workflow_draft_ack` | Mac | `accepted`, or `rejected` with `invalid_payload`, `paused` or `storage_failed` | none |
| `activity_sync` | Chrome | Revisioned snapshot of runs and mode | none |
| `active_reflection_open` | Chrome | Explicitly open Active Reflection on the Mac, optionally for a saved recording (`draftId`) | `active_reflection_ack` |
| `active_reflection_ack` | Mac | `opened`, or `unavailable` when no window can show the editor | none |
| `workflow_saved` | Mac | A workflow version the user saved in Active Reflection: ID, name and version only, never its steps | none |

## Rules both sides follow

1. **The Mac owns consent.** `enabled`, `learningEnabled` and `consentGeneration` are decided on the Mac. Chrome mirrors them from `hello_ack` and from any pushed `consent_update`, and ignores a stale generation. A new generation, or learning turning off on either side, means both discard what they learned.
2. **The Mac can push.** It keeps a registry of connections and broadcasts `consent_update` (and candidate changes) without being asked.
3. **Activity is a snapshot, latest wins.** `activity_sync.revision` increases within one Chrome session. The Mac ignores anything not newer, resets on `hello`, and keeps activity in memory only. Chrome debounces it (400 ms) and sends no runs while paused.
4. **Saved recordings are an outbox.** Chrome keeps each recording until `workflow_draft_ack` says `accepted`, and resends on every connect. `paused` and `storage_failed` keep it queued; `invalid_payload` stops resending. The Mac answers a malformed `workflow_draft` with `invalid_payload` instead of dropping it, and Chrome retires a draft that fails its own check before sending, so nothing is resent forever.
5. **Names and structure, never content.** Runs carry site names and workflow names. Steps carry structural paths (`/:owner/:repo/pull/:id`) and the kind of control clicked. Never full URLs, query strings, page text or keystrokes. Closed schemas make a smuggled field a hard rejection on both sides (see `fixtures/invalid-payload/activity_sync_extra_field.json`).
6. **Reject, don't repair.** A malformed payload is refused whole and logged without its contents.

## Changing the protocol

1. Add or change `payloads/<Type>.schema.json`, the `type` enum in `envelope.schema.json`, and the type's `if`/`then` entry in the envelope's `allOf` (every type has one, so the envelope schema alone validates payloads); update `.agents/skills/butler-contracts/resources/canonical-schemas.json` to match.
2. Add `fixtures/valid/<type>.json` and the three `fixtures/invalid-payload/<type>_*.json` files.
3. Mirror it in Zod (`BRIDGE_MESSAGE_TYPES`, the payload schema, `BRIDGE_PAYLOAD_SCHEMAS`, the envelope union, `BridgePayloadByType`) and in Swift (`BridgeEnvelope.MessageType`, the payload struct with `rejectUnknownKeys`, the `BridgePayload` cases).
4. Run the suites; the fixture counts are derived from the type list, so a missing fixture fails:

```sh
cd core/chrome/workflow-mirror && bun run test:unit
cd core/macos && swift test --filter BridgeContract
python3 .agents/skills/butler-contracts/scripts/check_contracts.py
uv run --with jsonschema python3 shared/schemas/validate_fixtures.py
```

A breaking change (removing a field, narrowing a type, changing meaning) needs a new `protocolVersion` and an ADR in `docs/engineering-intelligence/adr/`.
