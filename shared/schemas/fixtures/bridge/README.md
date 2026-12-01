# BridgeEnvelope fixtures

Shared test vectors for `BridgeEnvelope.schema.json`. Both runtimes load these files, so a change on one side that breaks the other fails CI:

- Swift: `core/macos/Tests/ButlerMacHostTests/BridgeContractTests.swift`
- TypeScript: `core/chrome/workflow-mirror/src/contracts/bridge.test.ts`

| Folder | Rule |
|---|---|
| `valid/` | One file per message type (10, including the helper's `host_status`). It must parse on both sides, and Swift must re-encode it to the same JSON. |
| `invalid/` | Each file breaks one schema rule. Zod (strict) must reject all of them. Swift rejects the ones `Codable` can detect; the rest are listed as known gaps in the Swift test. |

Keep payloads free of real paths, page text, or user data.
