# WorkflowDraft / WorkflowDraftAck fixtures

Payload-level vectors for `workflow_draft` and `workflow_draft_ack` (see `../../WorkflowDraft.schema.json` and `../../WorkflowDraftAck.schema.json`). Both runtimes load them:

- Swift: `core/macos/Tests/ButlerMacHostTests/WorkflowDraftContractTests.swift`
- TypeScript: `core/chrome/workflow-mirror/src/contracts/workflowDraft.test.ts`

`workflow-draft/` and `workflow-draft-ack/` each hold `valid/` (must parse on both sides) and `invalid/` (each breaks one schema rule; both sides must reject). Envelope-level vectors for the two message types live in `../bridge/valid/`.
