---
title: "03. Core Data Model & Entity Schemas"
source: "../raw-project.md (§ 5)"
---

# Core Data Model

All persistence, IPC, and orchestration components operate on five typed entities.

## 1. Task Envelope

Every workflow run must be represented as a portable `Task Envelope`.

```json
{
  "task_id": "string",
  "schema_version": "string",
  "intent": "string",
  "origin": {
    "surface": "chrome | macos | shortcuts | api",
    "app": "string",
    "document_id": "string",
    "url": "string",
    "selection_range": [0, 0]
  },
  "inputs": [
    {
      "input_id": "string",
      "type": "text | file | url | database_record | screenshot",
      "source": "string",
      "content_ref": "string",
      "permissions": []
    }
  ],
  "context": {
    "project_ref": "string",
    "related_notes": [],
    "recent_llm_threads": [],
    "user_preferences": {}
  },
  "workflow_id": "string | null",
  "plan": [],
  "status": "draft | awaiting_approval | running | blocked | completed | failed | cancelled",
  "artifacts": [],
  "tool_calls": [],
  "approvals": [],
  "audit": []
}
```

## 2. Workflow

```json
{
  "workflow_id": "string",
  "name": "string",
  "trigger": "string",
  "steps": [],
  "input_schema": {},
  "output_schema": {},
  "required_permissions": [],
  "confidence": 0.0,
  "usage_count": 0,
  "created_from": "user_saved | inferred",
  "version": 1
}
```

## 3. Workflow Run

```json
{
  "run_id": "string",
  "task_id": "string",
  "workflow_id": "string",
  "started_at": "ISO8601",
  "completed_at": "ISO8601 | null",
  "status": "string",
  "plan": [],
  "artifacts": [],
  "tool_calls": [],
  "user_edits": [],
  "outcome": {}
}
```

## 4. Tool Call

```json
{
  "call_id": "string",
  "run_id": "string",
  "step_id": "string",
  "tool": "string",
  "connector": "string",
  "arguments": {},
  "argument_validation": "passed | failed",
  "risk_level": "read | low_risk_write | high_risk_write",
  "requires_approval": true,
  "approval_status": "not_required | pending | approved | rejected | expired",
  "idempotency_key": "string",
  "result": {},
  "error": {},
  "started_at": "ISO8601",
  "completed_at": "ISO8601"
}
```

## 5. Learning Signal

```json
{
  "signal_id": "string",
  "run_id": "string",
  "workflow_id": "string",
  "step_id": "string",
  "field": "string",
  "model_output": "string",
  "user_correction": "string",
  "correction_type": "accept | edit | reject | reorder | remove_step | add_step",
  "lesson": "string"
}
```
