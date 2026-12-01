# BridgeEnvelope fixtures

Shared test vectors for `BridgeEnvelope.schema.json`. Both runtimes load these files, so a change on one side that breaks the other fails CI:

- Swift: `core/macos/Tests/ButlerMacHostTests/BridgeContractTests.swift`
- TypeScript: `core/chrome/workflow-mirror/src/contracts/bridge.test.ts`

| Folder | Rule |
|---|---|
| `valid/` | One file per message type (10, including the helper's `host_status`). It must parse on both sides, and Swift must re-encode it to the same JSON. |
| `invalid/` | Envelope-level violations (10 files). Both Zod (strict) and Swift `BridgeEnvelope` reject every one of them. |
| `invalid-payload/` | Per-type payload violations (`missing_field`, `wrong_type`, `extra_field` for all 10 types; 30 files). Both Zod and Swift `BridgePayload` reject every one of them. |

Keep payloads free of real paths, page text, or user data.
