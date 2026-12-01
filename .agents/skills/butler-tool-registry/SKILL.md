---
name: butler-tool-registry
description: >-
  Register, audit, and validate typed tools (llm.*, notes.*, database.*, web.*)
  and Notion-style Projects database mappings against the 15-field metadata spec,
  risk/approval matrix, and 6-step pre-call gate. Use when adding tools,
  connectors, or database integrations.
---

# Butler Tool Registry & Database Gate

Ensures every tool in `ToolRegistry` obeys the strict allow-list, 15 metadata fields, risk/approval matrix, and safe Notion `Projects` database rules.

## Composed Tools & Relationships
- **Calls:** `butler-contracts` (`check_contracts.py`) to validate every `ToolMetadata` definition against the canonical contract.
- **Called by:** `butler-verify-gate` (`run_gate.py`).
- **Specs:** [04-tool-registry.md](../../../plans/workflow-mirror/04-tool-registry.md), [09-database-integration.md](../../../plans/workflow-mirror/09-database-integration.md), and [AGENT-PROMPT.md](../../../plans/AGENT-PROMPT.md).

## Steps
1. Verify all tool metadata entries (defaulting to the canonical baseline or a `tool-registry.json` file if present):
   ```bash
   python3 .agents/skills/butler-tool-registry/scripts/validate_registry.py
   ```
2. When validating a concrete registry manifest on disk:
   ```bash
   python3 .agents/skills/butler-tool-registry/scripts/validate_registry.py --registry path/to/tool-registry.json --json
   ```
3. Before writing any `database.create_page` or `database.update_page_properties` step, confirm the plan calls `database.describe_schema` first, stores a pre-write snapshot, and includes a deterministic `idempotency_key`.

## Validation
- Exit code `0` confirms all allow-listed tools pass `butler-contracts` `ToolMetadata` checks and risk/approval consistency.
