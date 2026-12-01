---
name: butler-contracts
description: >-
  Manage and validate shared JSON data contracts (TaskEnvelope, Workflow,
  WorkflowRun, ToolCall, LearningSignal, BridgeEnvelope, SourceSnapshot,
  Candidate, OpenResult, and ToolMetadata) across macOS Swift, Chrome MV3
  TypeScript, and butler-bridge. Use when defining, modifying, or verifying
  cross-boundary schemas or payloads.
---

# Butler Contracts

Maintains schema parity between `ButlerCore` (Swift), `chrome/` (TypeScript/Zod), and `butler-bridge`.

## Composed Tools & Relationships
- **Called by:** `butler-tool-registry`, `butler-bridge-dev`, `butler-macos-dev`, `butler-chrome-dev`, `butler-verify-gate`.
- **Canonical contract specs:** [03-data-model.md](../../../plans/workflow-mirror/03-data-model.md), [butler-bridge.md](../../../analysis/butler-bridge.md), and [canonical-schemas.json](./resources/canonical-schemas.json).

## Steps
1. Verify contract integrity and required fields/enums:
   ```bash
   python3 .agents/skills/butler-contracts/scripts/check_contracts.py
   ```
2. Validate a specific payload file (e.g., `BridgeEnvelope`, `TaskEnvelope`, `ToolMetadata`) against canonical requirements:
   ```bash
   python3 .agents/skills/butler-contracts/scripts/check_contracts.py --validate BridgeEnvelope path/to/payload.json
   ```
3. Emit machine-readable output (`--json`) when invoked by downstream skills (`butler-tool-registry`, `butler-bridge-dev`, `butler-verify-gate`).

## Validation
- Exit code `0` confirms canonical contracts and any `shared/schemas/*.json` files match required fields and enums.
