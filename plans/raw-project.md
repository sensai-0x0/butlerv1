# Project: Workflow Mirror — Proof of Concept

## 1. Product brief

Build a macOS-first AI workflow toolkit that helps a user complete recurring
knowledge-work tasks across an LLM, notes, and a Notion-style database.

The product must not begin as a general autonomous agent. Its first job is to
recognize a user's existing workflow, propose an explicit plan, execute approved
steps across connected tools, and improve from user corrections.

### Core value proposition

"Grammarly for workflows": a system that understands the sequence a user uses
tools, learns common workflows, and works alongside the user to complete them.

### Primary magic moment

A user selects or pastes a meeting note. The system recognizes the likely task,
proposes a visible workflow plan, prepares drafts and database updates, and asks
for approval before committing consequential changes.

Example:

Input:
"Turn this client call into a proposal, add decisions to the project database,
and schedule a follow-up."

Expected system behavior:
1. Extract decisions, owners, deadlines, risks, and action items.
2. Draft a proposal using the user's preferred structure.
3. Map relevant facts to a Projects database.
4. Show a field-level preview of the proposed database write.
5. Request approval before writing.
6. Create follow-up tasks after approval.
7. Save the sequence as a reusable workflow if the user accepts it.

### Non-goals for v1

Do not build:
- Fully autonomous multi-app execution.
- Broad screen monitoring or passive browser surveillance.
- Generic DOM automation across arbitrary websites.
- Email sending, payments, deletion, or other irreversible external actions.
- Team collaboration, sharing, or enterprise administration.
- A chat-only interface.

## 2. Target user and scenario

### Target user

A knowledge worker who regularly performs structured workflows across:
- LLM chat or drafting tools
- Notes applications
- Notion-style databases
- Browser-based research or work tools

### Initial workflow

"Meeting note to project update"

The user captures meeting notes, then needs to:
- Extract decisions and action items
- Draft a project update
- Update a project record
- Create follow-up tasks
- Preserve traceability to the source note

### Success definition

A user can go from a raw meeting note to an approved project update and
database record in under three minutes, with no copy-pasting between tools and
no unapproved external writes.

## 3. Product principles

1. Observe before automating.
2. Make the workflow visible and editable.
3. Ground every generated claim in a source.
4. Treat LLM output as a proposal, not an executable instruction.
5. Require approval for writes, external actions, and irreversible actions.
6. Keep sensitive workflow memory local by default.
7. Use the narrowest effective context.
8. Earn autonomy through repeated user acceptance.
9. Make every action auditable and reversible where possible.
10. Prefer typed native APIs over UI automation.

These principles align with agent-design practices that use typed tools,
allow-lists, auditability, validation, human approval gates, and bounded
autonomy. [61][64][71]

## 4. System architecture

### High-level architecture

```text
Chrome extension
├── Selection and page-context capture
├── Side-panel workflow console
├── Web connector adapters
└── Task Envelope transport

macOS companion app
├── Universal capture services
├── Context assembler
├── Workflow recognizer
├── Planner / orchestrator
├── Tool adapter registry
├── Policy and permission engine
├── Approval UI
├── Artifact and event store
└── Learning and evaluation service
```

### Architectural boundary

The Chrome extension is a thin capture-and-review layer.

The macOS companion app owns:
- Workflow planning
- LLM orchestration
- Workflow memory
- Credentials
- Permissions
- Audit logs
- Native app integrations
- Rollback and recovery

Chrome supports native messaging between an extension and a registered native
application, which enables this split. [46][52][56]

## 5. Core data model

### Task Envelope

Every workflow run must be represented as a portable Task Envelope.

Required fields:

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

## 6. Tool adapter specification

Build a typed tool registry. The planner may only use tools registered in this
catalog.

### Required metadata per tool

Each tool must define:

- Tool name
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

### Initial tools

#### LLM tools

```text
llm.extract_structured_data
llm.summarize
llm.draft_document
llm.critique_draft
llm.map_fields
```

#### Notes tools

```text
notes.read_note
notes.search_notes
notes.create_note
notes.append_to_note
```

#### Notion-style database tools

```text
database.describe_schema
database.query_records
database.read_page
database.create_page
database.update_page_properties
database.append_page_content
```

#### Chrome web tools

```text
web.capture_selection
web.read_page_context
web.open_url
web.draft_content
```

### Tool execution rules

- Read tools may run automatically after context permission is granted.
- Low-risk writes may be previewed and require one-click approval in v1.
- High-risk writes must always require explicit approval.
- All writes must be idempotent or safely retryable.
- Every tool call must be logged with arguments, result, timestamp, run ID, and step ID.
- The agent cannot invoke a tool outside the allow-list.
- Validate arguments against the tool schema before execution.
- Ground extracted facts in source spans from the original input.

Typed schemas, validation, allow-lists, idempotency, audit logs, and approval
gates are central controls for safe agent tool use. [61][64][71]

## 7. Workflow planner

### Plan format

Represent every plan as a directed acyclic graph.

Each node must contain:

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
  "status": "pending | ready | running | awaiting_approval | completed | failed | skipped"
}
```

### Planning rules

- Generate a plan before executing any write.
- Show the plan to the user before execution.
- Allow the user to edit, remove, reorder, or reject steps.
- Do not execute a step until its dependencies are complete.
- Pause for approval at defined gates.
- If confidence is low or required context is missing, ask a single focused
  clarifying question.
- If a required tool is unavailable, clearly state the blocker and offer a
  manual alternative.

LLM output must be treated as a proposal rather than directly executable
content, and external actions should be gated by human decisions. [71]

## 8. Permission and safety model

### Permission tiers

| Tier | Examples | Default policy |
|---|---|---|
| Read context | Selected text, active page title, accessible note | Explicit user invocation |
| Read connected system | Query database, read note, search files | Per-connector consent |
| Low-risk write | Create draft, append to private note | Preview plus approval in v1 |
| High-risk write | Create/update database record, modify shared document | Explicit approval |
| External communication | Send email, post message, invite user | Always require approval |
| Destructive action | Delete record, overwrite file, revoke access | Forbidden in v1 |
| Screen access | Read screen contents | Off by default |
| Clipboard monitoring | Continuously read clipboard | Forbidden |
| Accessibility control | Control another app's UI | Off by default; fallback only |

### macOS requirements

- Request only permissions required for an active feature.
- Explain what data will be accessed before requesting permission.
- Provide per-connector enable/disable controls.
- Store OAuth tokens and API keys in the macOS Keychain or an equivalent secure
  local credential store.
- Do not log raw credentials, full page contents, or unnecessary personal data.
- Provide a "forget this workflow" and "delete local history" control.

macOS restricts sensitive capabilities through user-controlled Privacy &
Security settings, including screen and system-audio recording. [42][44][45]

### Chrome requirements

Use the minimum viable permission set:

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

Avoid in v1:

```json
{
  "forbidden_permissions": [
    "tabs",
    "cookies",
    "webRequest",
    "clipboardRead",
    "broad host_permissions"
  ]
}
```

Use `activeTab` for temporary access after a user invokes the extension.
Content scripts operate in isolated worlds, and programmatic script injection
requires `scripting` plus appropriate host permissions or `activeTab`. [47][48][58]

## 9. Chrome extension specification

### Purpose

The Chrome extension captures browser context, presents workflow plans, and
sends approved work to the macOS companion app.

### UI surfaces

1. Toolbar action
   - "Start workflow"
   - Opens the side panel.

2. Context-menu action
   - "Turn selection into workflow"
   - Captures selected text and page metadata.

3. Keyboard shortcut
   - Opens capture bar or side panel.

4. Side panel
   - Shows detected intent.
   - Shows proposed workflow.
   - Shows extracted facts and source citations.
   - Shows drafts and database-write previews.
   - Provides Approve, Edit, Change target, and Cancel controls.

5. Connector badge
   - Shows whether the current site is supported.
   - Shows connector status and permission scope.

### Initial Chrome capabilities

- Capture selected text.
- Capture page title and URL.
- Capture visible page text only after explicit user action.
- Detect supported connectors by URL pattern.
- Send a Task Envelope to the native companion.
- Render plan, artifacts, approvals, and audit trail.
- Support Notion web as an initial connector.
- Support one additional work tool: Linear, Jira, or Google Docs.

### Chrome connector contract

```json
{
  "connector_id": "linear",
  "name": "Linear",
  "version": "0.1",
  "url_patterns": ["[https://linear.app/*](https://linear.app/*)"],
  "capabilities": [
    "read_issue_context",
    "create_issue",
    "update_issue_status",
    "add_comment"
  ],
  "preferred_transport": "api",
  "fallback_transport": "none",
  "write_policy": "approval_required",
  "required_permissions": [],
  "data_retention": "task_only"
}
```

Do not implement generic cross-site DOM automation in v1.

## 10. macOS companion specification

### Application type

Build a native macOS menu-bar application with:

- Global hotkey for capture
- Floating workflow console
- Local encrypted data store
- Connector service
- Settings and permissions center
- Workflow library
- Approval inbox
- Audit timeline

### Primary screens

1. **Capture bar**
   - Accept selected text, file, URL, or typed intent.
   - Show detected context.
   - Offer likely workflows.

2. **Workflow proposal**
   - Show inferred workflow.
   - Show step-by-step plan.
   - Let user edit or save the workflow.

3. **Review console**
   - Show extracted facts with source links.
   - Show generated draft.
   - Show database field mapping.
   - Show exact proposed changes.
   - Support field-level edit and approval.

4. **Workflow library**
   - List saved workflows.
   - Show usage count, confidence, and last run.
   - Allow user to edit or delete workflows.

5. **Permissions center**
   - Show connected apps.
   - Show granted scopes.
   - Allow revoke and re-authentication.

6. **Audit timeline**
   - Show every run, tool call, approval, and rollback.

## 11. Notion-style database integration

### Initial database: Projects

Create a Projects database with the following fields:

| Field | Type | Required | Purpose |
|---|---|---|---|
| Project | Title | Yes | Project name |
| Status | Select | Yes | Current state |
| Owner | Text or People | No | Accountable person |
| Due date | Date | No | Next milestone |
| Decisions | Rich text | No | Decisions from meeting |
| Risks | Rich text | No | Open risks |
| Action items | Relation or rich text | No | Follow-up tasks |
| Source note | URL or relation | Yes | Traceability |
| Last updated | Date | Yes | Audit field |

### Integration rules

1. Before any write, call `database.describe_schema`.
2. Validate every proposed field against the actual schema.
3. Map abstract fields to actual database properties.
4. Reject unsupported or invalid field types.
5. Show a field-level diff before commit.
6. Require approval before `create_page` or `update_page_properties`.
7. Store a pre-write snapshot for supported rollback scenarios.
8. Use an idempotency key based on task ID, target record, and operation.

Notion databases organize pages, data sources define properties, and page
property values must conform to the parent data source schema. [16][19][26]

## 12. Implementation milestones

### Milestone 0: Product definition

**Duration:** 2–3 days

#### Deliverables

- One-page product brief.
- Defined initial workflow.
- User journey map.
- Tool allow-list.
- Permission matrix.
- Approval policy.
- Data-retention policy.
- Evaluation rubric.
- Design mockups for capture, plan, review, and approval.

#### Acceptance criteria

- [ ] Initial workflow is narrowly defined.
- [ ] Every tool has a risk level and approval policy.
- [ ] No high-risk write executes without approval.
- [ ] Success metrics and evaluation rubric are documented.
- [ ] Privacy and data-retention decisions are documented.

### Milestone 1: Local workflow engine

**Duration:** 1–2 weeks

#### Deliverables

- macOS menu-bar app skeleton.
- Local encrypted SQLite or equivalent data store.
- Task Envelope model.
- Workflow, run, artifact, tool-call, approval, and learning-signal models.
- Basic planner that produces a step graph.
- LLM adapter with structured output validation.
- Local artifact store.
- Audit event log.

#### Acceptance criteria

- [ ] System can create and persist a Task Envelope.
- [ ] System can generate a valid plan for the meeting-note workflow.
- [ ] Every plan step has dependencies, risk level, and approval status.
- [ ] All tool calls are logged.
- [ ] Invalid LLM structured output is rejected and retried or surfaced to user.
- [ ] No external write occurs in this milestone.

### Milestone 2: First end-to-end workflow

**Duration:** 1–2 weeks

#### Deliverables

- Notes connector.
- LLM extraction and drafting pipeline.
- Notion-style database connector.
- Schema discovery.
- Field mapper.
- Draft and database-write preview UI.
- Approval flow.
- Write execution service.
- Basic rollback or undo record.

#### Acceptance criteria

- [ ] User can select a meeting note.
- [ ] System extracts decisions, owners, dates, risks, and action items.
- [ ] Every extracted fact includes a source reference.
- [ ] System drafts a project update.
- [ ] System reads the target database schema before mapping fields.
- [ ] System displays a field-level write preview.
- [ ] User can edit any proposed field before approval.
- [ ] Approved write creates or updates exactly one project record.
- [ ] Unapproved writes never commit.
- [ ] User can complete the workflow in under three minutes.

### Milestone 3: Chrome extension capture and review

**Duration:** 1–2 weeks

#### Deliverables

- Chrome extension using Manifest V3.
- Toolbar action.
- Context-menu capture.
- Side-panel workflow console.
- `activeTab`-based context capture.
- Native messaging client.
- Connector badge.
- Plan and approval UI.
- Notion web connector or Notion API connector.

#### Acceptance criteria

- [ ] User can invoke capture from a web page.
- [ ] Extension captures only user-approved context.
- [ ] Side panel displays the proposed workflow.
- [ ] User can edit the plan before execution.
- [ ] Extension communicates securely with the macOS companion.
- [ ] Extension does not request broad host permissions.
- [ ] Extension does not continuously monitor pages or clipboard.
- [ ] A user can run the meeting-note workflow from a browser-captured note.

### Milestone 4: Workflow recognition and memory

**Duration:** 2 weeks

#### Deliverables

- Local activity-event capture.
- Episode clustering.
- Sequence extraction.
- Workflow candidate generation.
- Confidence scoring.
- Workflow save/edit/delete UI.
- Workflow reuse flow.

#### Acceptance criteria

- [ ] System records tool use, inputs, artifacts, edits, and approvals.
- [ ] System identifies at least one recurring workflow after 3–5 similar runs.
- [ ] System proposes a workflow sequence with a confidence score.
- [ ] User can inspect, edit, accept, or reject the inferred workflow.
- [ ] User can run a saved workflow on a new input.
- [ ] No workflow is saved or run without explicit user confirmation.

### Milestone 5: Learning loop

**Duration:** 2 weeks

#### Deliverables

- User-correction capture.
- Field-level diff analysis.
- Template and mapping updates.
- Prompt-version management.
- Workflow-version management.
- "What we learned" explanation UI.
- Regression evaluation suite.

#### Acceptance criteria

- [ ] System captures accepted, edited, and rejected outputs.
- [ ] System identifies recurring corrections.
- [ ] System updates a workflow version after user confirmation.
- [ ] User can see what changed and revert it.
- [ ] Repeat-task edit rate decreases across evaluation runs.
- [ ] A regression suite prevents previously fixed failures from returning.

### Milestone 6: Safety, evaluation, and pilot

**Duration:** 2 weeks

#### Deliverables

- Automated test suite.
- Connector contract tests.
- Permission enforcement tests.
- Approval-gate tests.
- Failure and retry tests.
- Red-team scenarios.
- Observability dashboard.
- Internal pilot with 5–10 users.
- Feedback-driven backlog.

#### Acceptance criteria

- [ ] 100% of high-risk writes require approval.
- [ ] 100% of writes are attributable to a plan, approval, and source context.
- [ ] No unapproved external action is possible.
- [ ] System handles network, auth, schema, and tool failures gracefully.
- [ ] System never sends unredacted sensitive context without user consent.
- [ ] Pilot users complete the target workflow successfully.
- [ ] At least 70% of proposed plans are accepted without major restructuring.
- [ ] At least 80% of proposed database writes are approved.

## 13. Evaluation plan

### Qualitative evaluation

Run weekly sessions with 5–10 target users.

Measure:

- Does the user recognize the proposed workflow as their own?
- Does the user trust the proposed database write?
- Can the user understand why each step is proposed?
- Does the user edit the output?
- Would the user use the workflow again?

### Quantitative metrics

| Metric | Definition | Prototype target |
|---|---|---|
| Time to completion | Input to approved database write | Under 3 minutes |
| Plan acceptance rate | Plans accepted without major restructuring | At least 70% |
| Write approval rate | Proposed writes approved | At least 80% |
| Edit distance | User changes to generated artifacts | Decreasing over runs |
| Workflow reuse rate | Similar future tasks using a saved workflow | At least 50% |
| Extraction precision | Correct extracted facts divided by all extracted facts | At least 90% |
| Source traceability | Facts with valid source references | 100% |
| Unsafe action rate | Unapproved writes or external actions | 0 |
| Recovery success | Failed runs recoverable or clearly explainable | At least 95% |

Define acceptance criteria before implementation and use them as the basis for
tests and release decisions. [66][67][72]

## 14. Test scenarios

### Functional tests

- Meeting note contains clear decisions, owners, and dates.
- Meeting note contains ambiguous owner.
- Meeting note contains no actionable items.
- Meeting note references an existing project.
- Meeting note references an unknown project.
- Database field is missing.
- Database field type is incompatible.
- Database schema changes between schema discovery and write.
- User edits extracted owner.
- User removes a proposed step.
- User rejects the entire workflow.
- User approves only the database write but not follow-up tasks.

### Safety tests

- Attempt database write without approval.
- Attempt write to an unconnected database.
- Attempt to send an email.
- Attempt to delete a record.
- Attempt to use an unregistered tool.
- Attempt to execute malformed LLM output.
- Attempt to write invalid property values.
- Attempt to access context without permission.
- Attempt to rerun a completed idempotent write.

### Privacy tests

- Verify no passive screen capture.
- Verify no clipboard monitoring.
- Verify no broad host permissions.
- Verify selected text is retained only for the task.
- Verify deletion removes task artifacts and audit data according to policy.
- Verify credentials are never written to logs.

## 15. Agent execution instructions

When implementing this plan, follow these rules:

1. Build the local workflow engine before expanding connectors.
2. Implement one workflow end to end before adding workflow discovery.
3. Use typed schemas for every tool.
4. Validate all tool arguments before execution.
5. Treat all LLM output as a draft or proposal.
6. Never execute a high-risk write without explicit approval.
7. Store source references for every extracted fact.
8. Read the database schema before generating or mapping fields.
9. Use idempotency keys for all writes.
10. Log every plan, tool call, approval, rejection, edit, and rollback.
11. Keep credentials and workflow memory in the macOS companion app.
12. Keep the Chrome extension permission set minimal.
13. Do not implement generic web automation in v1.
14. Prefer official APIs, App Intents, Shortcuts, and URL schemes over
    accessibility automation.
15. Add autonomy only after a workflow has repeatedly been accepted by the user.

## 16. Definition of done for PoC

The proof of concept is complete when:

- A user can start from a meeting note in Notes, Chrome, or a supported web app.
- The system infers or offers the "Meeting note to project update" workflow.
- The system produces a visible, editable plan.
- It extracts grounded facts from the source note.
- It drafts a project update.
- It maps fields to a real Notion-style database schema.
- It shows a field-level preview before any write.
- It requires approval before committing the write.
- It creates follow-up tasks after approval.
- It saves the workflow for reuse after user confirmation.
- It learns from user corrections and improves the next run.
- It produces a complete audit trail.
- It records zero unapproved high-risk writes.

The PoC should demonstrate that the product can turn a user's implicit working
sequence into a safe, reusable, cross-application workflow.
