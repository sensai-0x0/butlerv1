# Butler / Workflow Mirror — Shared JSON Schemas (`Stage 0`)

Canonical **JSON Schema (Draft 2020-12)** source-of-truth contracts shared across:
- `core/macos/` (`ButlerCore` Swift `Codable` models, `ButlerMacHost`, `ButlerBridgeHost`)
- `core/chrome/` (`src/contracts/` TypeScript types & Zod validators)

## Schemas

| Schema File | Entity | Purpose |
|---|---|---|
| [TaskEnvelope.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/TaskEnvelope.schema.json) | `TaskEnvelope` | Portable task unit (intent, origin, inputs, DAG plan, artifacts, tool calls, approvals, audit) |
| [Workflow.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/Workflow.schema.json) | `Workflow` | Versioned reusable workflow definition (`user_saved` / `inferred`) |
| [WorkflowRun.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/WorkflowRun.schema.json) | `WorkflowRun` | Run trace including tool calls, user edits, and outcome |
| [PlanStep.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/PlanStep.schema.json) | `PlanStep` | DAG node with `depends_on`, `preconditions`, `risk_level`, `approval_required`, `on_failure` |
| [ToolMetadata.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/ToolMetadata.schema.json) | `ToolMetadata` | 15-field metadata contract required for every allow-listed tool |
| [ToolCall.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/ToolCall.schema.json) | `ToolCall` | Audited, schema-validated tool execution record with approval and idempotency key |
| [LearningSignal.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/LearningSignal.schema.json) | `LearningSignal` | Structured correction/acceptance signal (`accept`, `edit`, `reject`, `reorder`, `remove_step`, `add_step`) |
| [`../bridge/`](../bridge/README.md) | `BridgeEnvelope` + payloads | Moved: the butler-bridge protocol (envelope, per-message payloads, fixtures) now lives in `shared/bridge/` |
| [SourceSnapshot.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/SourceSnapshot.schema.json) | `SourceSnapshot` | Minimal context snapshot with monotonic `generation` token |
| [Candidate.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/Candidate.schema.json) | `Candidate` | Bounded, version-scoped suggestion offered by `ButlerCore` |
| [OpenResult.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/OpenResult.schema.json) | `OpenResult` | Post-await revalidated execution outcome |
| [ProjectsRecord.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/ProjectsRecord.schema.json) | `ProjectsRecord` | Canonical Notion-style `Projects` database record schema |
| [ChromeConnectorContract.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/ChromeConnectorContract.schema.json) | `ChromeConnectorContract` | Least-privilege scoped browser connector contract |
| [BrowserSnapshot.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/BrowserSnapshot.schema.json) | `BrowserSnapshot` | Minimal Chrome Service Worker snapshot (no HTML/passwords) |
| [W3CAnchor.schema.json](file:///Users/nullzero/Metacogna/butler/shared/schemas/W3CAnchor.schema.json) | `W3CAnchor` | Fail-closed TextQuoteSelector anchor for `CSS.highlights` |
| [ContextObject.schema.json](./ContextObject.schema.json) | `ContextObject` | Normalised active-surface observation (app, scoped text block, confidence, privacy) for the selection assistant |
| [../bridge/payloads/WorkflowDraft.schema.json](../bridge/payloads/WorkflowDraft.schema.json) | `WorkflowDraft` | `workflow_draft` payload. Lives with the bridge protocol in `shared/bridge/` |
| [../bridge/payloads/WorkflowDraftAck.schema.json](../bridge/payloads/WorkflowDraftAck.schema.json) | `WorkflowDraftAck` | `workflow_draft_ack` payload. Lives with the bridge protocol in `shared/bridge/` |
| [GoalBlueprint.schema.json](./GoalBlueprint.schema.json) | `GoalBlueprint` | Guided Goals: reusable goal definition (discovery questions, stage DAG, tasks by capability, documents). Semantic rules in `shared/blueprints/blueprint_rules.py` and Swift `GoalBlueprintValidator`; fixtures in `fixtures/goal-blueprint/{valid,invalid,invalid-semantic}` |
| [runtime/RuntimeEnvelope.schema.json](./runtime/RuntimeEnvelope.schema.json) | `RuntimeEnvelope` | Frame on the Butler for Mac ↔ `butler_runtime` stdio channel: request, response, error, or stream event (ADR-0014) |
| [runtime/RuntimeMethods.schema.json](./runtime/RuntimeMethods.schema.json) | `RuntimeMethods` | Params and results for `runtime.*` and `host.*` methods |
| [runtime/RuntimeError.schema.json](./runtime/RuntimeError.schema.json) | `RuntimeError` | Typed error taxonomy (`provider_rate_limited`, `schema_violation`, …) |
| [runtime/ModelRequest.schema.json](./runtime/ModelRequest.schema.json) | `ModelRequest` | Provider-neutral request; Butler sends the history it owns (ADR-0015) |
| [runtime/ModelResponse.schema.json](./runtime/ModelResponse.schema.json) | `ModelResponse` | Provider-neutral response; tool calls are proposals only (ADR-0017) |
| [runtime/ModelEvent.schema.json](./runtime/ModelEvent.schema.json) | `ModelEvent` | Streaming event union: `text_delta`, `tool_call_delta`, `structured_delta`, `usage`, `done`, `error` |
| [runtime/ModelCapabilities.schema.json](./runtime/ModelCapabilities.schema.json) | `ModelCapabilities` | Per provider/model capabilities, never flattened |
| [runtime/SuggestedGoalBlueprint.schema.json](./runtime/SuggestedGoalBlueprint.schema.json) | `SuggestedGoalBlueprint` | A goal the model suggests from Ask (title, objective, ordered steps); a proposal only, separate from Guided Goals. Fixtures in `fixtures/suggested-goal/{valid,invalid}` |

## Validation

Run the contract checker directly or through the composed gate:

```bash
python3 .agents/skills/butler-contracts/scripts/check_contracts.py
python3 .agents/skills/butler-verify-gate/scripts/run_gate.py
```
