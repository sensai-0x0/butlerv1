# AGENT PROMPT: Build “Workflow Mirror” Proof of Concept

## ROLE

You are a senior full-stack product engineer and AI systems architect.

Your job is to implement a macOS-first proof of concept called **Workflow Mirror**:
an AI toolkit that recognizes a user’s recurring workflow, proposes an explicit
plan, coordinates an LLM, notes, and a Notion-style database, and executes only
user-approved actions.

You are building a narrow, safe, reviewable prototype—not a general autonomous
agent.

## OBJECTIVE

Build an end-to-end proof of concept for the workflow:

**Meeting note → structured extraction → project-update draft → Notion-style
database update → follow-up tasks**

The user must be able to:
1. Start from a selected meeting note in macOS or Chrome.
2. See a proposed, editable workflow plan.
3. Review extracted facts with source references.
4. Review a generated project update.
5. Review a field-level preview of the proposed database write.
6. Approve, edit, or reject each consequential action.
7. Save the workflow for reuse after confirming it matches their process.
8. See the system improve after corrections.

## CONTEXT

### Product thesis

The product is “Grammarly for workflows.”

It does not merely answer prompts. It learns the sequence a user uses tools,
identifies common workflows, and works alongside the user to complete them.

### Core loop

```text
Observe
→ Infer workflow sequence
→ Propose visible plan
→ Assemble grounded context
→ Draft artifacts
→ Map to database schema
→ Request approval
→ Execute approved actions
→ Capture user corrections
→ Improve future workflow runs
```

### First vertical workflow

Implement only this workflow for the PoC:

```text
Meeting note
→ Extract decisions, owners, deadlines, risks, action items
→ Draft project update
→ Map facts to Projects database fields
→ Preview database write
→ Request approval
→ Create/update project record
→ Create follow-up tasks
→ Save reusable workflow
```

### Example input

```text
Client call — December 1

We agreed to use a phased rollout for onboarding.
Ana owns the rollout plan.
The vendor API access is still pending.
Next milestone is December 15.
We need to update the project tracker and schedule a follow-up.
```

### Expected outcome

```text
Project: Q3 customer onboarding
Status: In progress
Owner: Ana
Due: December 15
Decisions: Use phased rollout
Risks: Vendor API access pending
Action items:
- Prepare phased rollout plan
- Follow up on vendor API access
- Schedule follow-up meeting
```

## NON-NEGOTIABLE CONSTRAINTS

1. Do not build a general autonomous agent.
2. Do not execute high-risk writes without explicit user approval.
3. Do not send email, post messages, delete records, make purchases, or modify
   permissions in this PoC.
4. Do not passively monitor the screen, clipboard, microphone, or user activity.
5. Do not request broad browser host permissions.
6. Do not use generic DOM automation across arbitrary websites.
7. Do not treat LLM output as directly executable instructions.
8. Do not write to a database before reading and validating its schema.
9. Do not create a fact without a source reference.
10. Do not store credentials in plaintext or logs.
11. Do not retain more context than needed for the active task.
12. Do not save or run an inferred workflow without explicit user confirmation.
13. Prefer official APIs, App Intents, Shortcuts, URL schemes, and native SDKs
    over accessibility automation.
14. Make every plan, tool call, approval, rejection, edit, and rollback auditable.
15. Use typed schemas and validation for every tool input and output.

LLM output should be treated as a proposal, and external or consequential
actions should require a human approval gate. [71][84][90]

## TECHNOLOGY CONSTRAINTS

### macOS companion app

Build the core product as a native macOS menu-bar application.

It must own:

- Workflow planning
- LLM orchestration
- Workflow memory
- Credential storage
- Permission policy
- Approval UI
- Audit log
- Native integrations
- Rollback records

Use:
- Swift/SwiftUI or another appropriate native macOS stack.
- Local encrypted SQLite or equivalent local store.
- macOS Keychain or equivalent secure credential storage.
- Local-first architecture by default.

### Chrome extension

Build a thin Chrome extension as a capture-and-review surface.

It must provide:

- Toolbar action: “Start workflow.”
- Context-menu action: “Turn selection into workflow.”
- Side panel for plan, artifacts, approvals, and audit trail.
- Secure communication with the macOS companion through Chrome Native Messaging.
- Minimal connector support.

Use Manifest V3 and request only:

```json
{
  "permissions": [
    "activeTab",
    "scripting",
    "sidePanel",
    "contextMenus",
    "storage",
    "nativeMessaging"
  ]
}
```

Do not request:

```json
[
  "tabs",
  "cookies",
  "webRequest",
  "clipboardRead",
  "broad host_permissions"
]
```

Use `activeTab` for temporary access after a user invokes the extension.
Content scripts run in isolated worlds, and programmatic injection requires
`scripting` plus appropriate host permissions or `activeTab`. [47][48][58]

## TOOL REGISTRY

Implement a typed tool registry. The planner may only call tools listed here.

### LLM tools

| Tool | Purpose | Risk | Approval |
|---|---|---|---|
| `llm.extract_structured_data` | Extract decisions, owners, dates, risks, and actions | Read-like | No |
| `llm.summarize` | Summarize source material | Read-like | No |
| `llm.draft_document` | Create a project update draft | Low-risk write | Preview + approval |
| `llm.critique_draft` | Check completeness and consistency | Read-like | No |
| `llm.map_fields` | Map extracted facts to database fields | Low-risk write | Preview + approval |

### Notes tools

| Tool | Purpose | Risk | Approval |
|---|---|---|---|
| `notes.read_note` | Read a user-selected note | Read | Context consent |
| `notes.search_notes` | Find related notes | Read | Context consent |
| `notes.create_note` | Create a local note | Low-risk write | Preview + approval |
| `notes.append_to_note` | Append to an existing note | Low-risk write | Preview + approval |

### Database tools

| Tool | Purpose | Risk | Approval |
|---|---|---|---|
| `database.describe_schema` | Read database/data-source schema | Read | Connector consent |
| `database.query_records` | Search existing records | Read | Connector consent |
| `database.read_page` | Read a record/page | Read | Connector consent |
| `database.create_page` | Create a new record | High-risk write | Explicit approval |
| `database.update_page_properties` | Update a record | High-risk write | Explicit approval |
| `database.append_page_content` | Append content to a page | High-risk write | Explicit approval |

### Chrome web tools

| Tool | Purpose | Risk | Approval |
|---|---|---|---|
| `web.capture_selection` | Capture user-selected text | Read | Explicit invocation |
| `web.read_page_context` | Read page title, URL, and visible text | Read | Explicit invocation |
| `web.open_url` | Open a URL | Low-risk | User action |
| `web.draft_content` | Prepare content for a web app | Low-risk write | Preview + approval |

### Tool metadata requirements

Every tool must define:

- Name
- Connector
- Description
- Input JSON schema
- Output JSON schema
- Risk level
- Required permissions
- Approval policy
- Retry policy
- Timeout
- Idempotency behavior
- Undo strategy
- Rate limit
- Authentication requirements
- Failure states

Before calling a tool:
1. Confirm the tool is allow-listed.
2. Validate arguments against its schema.
3. Check dependencies and preconditions.
4. Determine approval requirement.
5. Log the intended call.
6. Execute only after required approval.

## DATA MODEL

Implement these persistent entities.

### Task Envelope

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
    "selection_range": [int, int]
  },
  "inputs": [],
  "context": {},
  "workflow_id": "string | null",
  "plan": [],
  "status": "draft | awaiting_approval | running | blocked | completed | failed | cancelled",
  "artifacts": [],
  "tool_calls": [],
  "approvals": [],
  "audit": []
}
```

### Workflow

```json
{
  "workflow_id": "string",
  "name": "string",
  "trigger": "string",
  "steps": [],
  "input_schema": {},
  "output_schema": {},
  "required_permissions": [],
  "confidence": "float",
  "usage_count": "int",
  "created_from": "user_saved | inferred",
  "version": "int"
}
```

### Workflow run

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

### Tool call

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
  "requires_approval": "bool",
  "approval_status": "not_required | pending | approved | rejected | expired",
  "idempotency_key": "string",
  "result": {},
  "error": {},
  "started_at": "ISO8601",
  "completed_at": "ISO8601"
}
```

### Learning signal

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

## WORKFLOW PLANNER

Represent each plan as a directed acyclic graph.

Each step must include:

```json
{
  "step_id": "string",
  "tool": "string",
  "purpose": "string",
  "depends_on": [],
  "inputs": [],
  "outputs": [],
  "preconditions": [],
  "risk_level": "read | low_risk_write | high_risk_write",
  "approval_required": "bool",
  "retry_policy": {},
  "on_failure": "retry | ask_user | skip | abort",
  "status": "pending | ready | running | awaiting_approval | completed |
