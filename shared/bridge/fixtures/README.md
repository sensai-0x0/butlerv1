# BridgeEnvelope fixtures

Shared test vectors for `BridgeEnvelope.schema.json`. Both runtimes load these files, so a change on one side that breaks the other fails CI:

- Swift: `core/macos/Tests/ButlerMacHostTests/BridgeContractTests.swift`
- TypeScript: `core/chrome/workflow-mirror/src/contracts/bridge.test.ts`

| Folder | Rule |
|---|---|
| `valid/` | One file per message type (16, including the helper's `host_status`). It must parse on both sides, and Swift must re-encode it to the same JSON. |
| `invalid/` | Envelope-level violations (10 files). Both Zod (strict) and Swift `BridgeEnvelope` reject every one of them. |
| `invalid-payload/` | Per-type payload violations: `missing_field` (when the type has a required field), `wrong_type` and `extra_field` for all 16 types; 47 files. The envelope schema, Zod and Swift `BridgePayload` all reject every one of them. |

Keep payloads free of real paths, page text, or user data.

## Deeper payload sets

`workflow-draft/` and `workflow-draft-ack/` hold payload-only vectors (no envelope) for the two saved-recording messages, with `valid/` and `invalid/` folders. They cover the rules a single `invalid-payload` file can't: step limits, name length, nullable `path`, and the ack's "reason exactly when rejected" rule. Loaded by `WorkflowDraftBridgeTests.swift`, `src/contracts/workflowDraft.test.ts` and `shared/schemas/validate_fixtures.py`.

