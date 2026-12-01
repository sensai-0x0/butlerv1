# AGENT BRIEF: Chrome Extension Architecture for Workflow Mirror

## Objective

Build the Chrome extension as a thin, permission-conscious capture-and-review
layer for the Workflow Mirror proof of concept. It is a React Vite in Typescript application. 

The extension must:
1. Capture user-selected context from a web page.
2. Send that context to a local macOS companion application.
3. Display a workflow proposal, extracted facts, drafts, and approval requests.
4. Let the user review, edit, approve, or reject consequential actions.
5. Communicate securely with the macOS workflow engine through Native Messaging.

Do not build a general autonomous browser agent. Do not passively monitor pages,
clipboard, screen activity, or user behavior.

## Core mental model

Treat the Chrome extension as:

```text
Manifest = permission slip and blueprint
Service worker = coordinator
Side panel = user-facing workspace
Content script = eyes and hands on a specific page
Storage = small notepad
Messaging = internal nervous system
Native messaging = secure bridge to the local product
```

The extension captures and reviews. The macOS companion plans, remembers,
authenticates, executes, audits, and rolls back.

## Required architecture

```text
Chrome extension
├── Content script
│   └── Captures selected text, URL, and page title
├── Background service worker
│   ├── Receives capture events
│   ├── Creates Task Envelope
│   ├── Routes messages
│   └── Communicates with macOS companion
├── Side panel
│   ├── Shows workflow plan
│   ├── Shows extracted facts and sources
│   ├── Shows draft and database diff
│   └── Handles approvals
└── Native messaging bridge
    └── Sends Task Envelope to macOS companion

macOS companion app
├── Workflow planner
├── LLM orchestration
├── Workflow memory
├── Credentials
├── Permission policy
├── Approval policy
├── Audit log
└── Notion / notes / calendar connectors
```

Chrome extensions can communicate with a registered native application through
Native Messaging; the extension must declare the `nativeMessaging` permission.
Native messaging cannot be called directly from content scripts; route it through
the background service worker. [133][135]

## Component responsibilities

### Manifest

Create a Manifest V3 `manifest.json` in the extension root.

It must declare:
- Extension name, version, and description
- Minimum required permissions
- Side panel entry point
- Background service worker
- Toolbar action
- Context menu behavior
- Content-script configuration only if statically required

Use Manifest V3. Chrome identifies Manifest V3 as the current extension platform. [95][101]

### Service worker

Implement a background service worker as the extension coordinator.

It must:
- Listen for toolbar clicks.
- Listen for context-menu selections.
- Receive captured context from content scripts.
- Create and validate a Task Envelope.
- Send the Task Envelope to the macOS companion.
- Receive workflow proposals, run updates, artifacts, and approval requests.
- Forward state updates to the side panel.
- Handle errors, timeouts, and disconnected native hosts.

Do not use the service worker for:
- Long-lived workflow memory
- Credential storage
- LLM orchestration
- Database writes
- Audit history

Service workers are event-driven and may be terminated when idle. [128][129]

### Side panel

Use the Chrome Side Panel as the primary user interface.

The side panel must display:
- Detected intent
- Proposed workflow steps
- Extracted facts with source references
- Generated draft
- Proposed database field mapping
- Field-level database-write diff
- Approval controls
- Audit trail
- Errors and blocked steps

The user must be able to:
- Review the plan before execution.
- Edit, remove, or reorder steps.
- Edit extracted fields.
- Approve or reject a proposed write.
- Cancel the workflow.
- See why an action is blocked.

The side panel requires the `sidePanel` permission and is configured through
`side_panel.default_path`. [99][135]

### Content scripts

Use content scripts only for explicit, user-initiated capture.

They may:
- Read selected text.
- Read page title and URL.
- Read visible page text after explicit user action.
- Render a minimal capture affordance if needed.

They must not:
- Run automatically on every page.
- Monitor scrolling, clicks, keystrokes, or clipboard.
- Scrape pages continuously.
- Automate arbitrary websites.
- Access credentials or cookies.
- Send data without user initiation.

Content scripts run in an isolated world and require host permissions or
programmatic injection with `activeTab`. [47][48][58]

### Storage

Use `chrome.storage` only for lightweight, non-sensitive extension state.

Allowed:
- Pending task ID
- Last capture metadata
- UI preferences
- Connector enabled/disabled status
- Temporary workflow-run display state

Forbidden:
- OAuth tokens
- API keys
- Full page contents
- Meeting notes
- LLM conversation history
- Database credentials
- Workflow audit logs
- User documents

The `chrome.storage` API is for extension-specific user data and state. [125]

## Permissions policy

Use the minimum permission set:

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

Use `activeTab` for temporary access after an explicit user action. Use
programmatic script injection only when necessary. Most Chrome extension APIs
require permissions declared in the manifest, and nonessential permissions should
be optional. [119][120][124][130]

## Native messaging protocol

Implement a versioned JSON message protocol between the Chrome extension and
macOS companion.

### Extension to native

```ts
type ExtensionToNative =
  | { type: "CREATE_TASK"; payload: TaskEnvelope }
  | { type: "GET_WORKFLOW_PROPOSAL"; payload: { taskId: string } }
  | { type: "APPROVE_STEP"; payload: { runId: string; stepId: string } }
  | { type: "REJECT_STEP"; payload: { runId: string; stepId: string; reason?: string } }
  | { type: "CANCEL_RUN"; payload: { runId: string } };
```

### Native to extension

```ts
type NativeToExtension =
  | { type: "TASK_CREATED"; payload: { taskId: string } }
  | { type: "WORKFLOW_PROPOSAL"; payload: WorkflowProposal }
  | { type: "RUN_UPDATED"; payload: WorkflowRun }
  | { type: "APPROVAL_REQUIRED"; payload: ApprovalRequest }
  | { type: "ERROR"; payload: { code: string; message: string } };
```

Validate every incoming and outgoing message with Zod.

Never trust raw page content, connector responses, or native messages without
schema validation.

## Task Envelope

Every captured task must be represented as a Task Envelope.

```json
{
  "task_id": "string",
  "schema_version": "string",
  "intent": "string",
  "origin": {
    "surface": "chrome",
    "app": "string",
    "document_id": "string",
    "url": "string",
    "selection_range": [int, int]
  },
  "inputs": [
    {
      "input_id": "string",
      "type": "text | url | page_context",
      "source": "string",
      "content_ref": "string",
      "permissions": []
    }
  ],
  "context": {
    "project_ref": "string | null",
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

## Security rules

1. Keep the extension stateless except for lightweight pending-task metadata.
2. Store credentials, workflow memory, and audit logs in the macOS companion.
3. Route all LLM calls, planning, and database writes through the macOS companion.
4. Treat page content as untrusted input.
5. Validate all messages and connector responses.
6. Use explicit user invocation for every capture action.
7. Do not run content scripts on every page.
8. Do not request broad host permissions.
9. Do not use generic cross-site DOM automation.
10. Do not execute high-risk writes without explicit approval.
11. Do not send unredacted sensitive context without user consent.
12. Do not log credentials, tokens, or raw sensitive content.
13. Use React’s default escaping; never inject untrusted page content as HTML.
14. Ensure all extension code is locally bundled, consistent with Manifest V3. [92][95]

## Initial connector scope

Support only:

1. Generic web capture
2. Notion web or Notion API
3. One work tool: Linear, Jira, or Google Docs
4. LLM interface through the macOS companion

Each connector must declare:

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

Do not implement generic DOM automation in v1.

## Recommended stack

Use:

- TypeScript
- React
- Vite
- WXT
- Tailwind CSS
- Zod
- Zustand or TanStack Query
- Chrome Native Messaging
- Vitest
- Playwright

Use WXT because it provides a modern TypeScript-first extension development
experience while retaining explicit control over manifest, messaging, and
security boundaries. WXT supports Vitest for unit tests and Playwright or
Puppeteer for Chromium end-to-end tests. [102][104]

## User flow to implement

1. User selects text on a web page.
2. User chooses “Turn selection into workflow.”
3. Content script captures selection, URL, and page title.
4. Content script sends context to the service worker.
5. Service worker validates and creates a Task Envelope.
6. Service worker sends the envelope to the macOS companion.
7. Mac companion generates a workflow proposal.
8. Side panel displays the proposal.
9. User reviews extracted facts, draft, and database diff.
10. User approves or edits the proposed action.
11. Mac companion executes the approved action.
12. Side panel displays the result and audit trail.

## Acceptance criteria

The Chrome extension is complete when:

- [ ] User can invoke capture from a web page.
- [ ] Extension captures only user-approved context.
- [ ] Side panel displays the proposed workflow.
- [ ] Side panel displays extracted facts with source references.
- [ ] Side panel displays a draft and database-write preview.
- [ ] User can edit the plan before execution.
- [ ] User can approve, reject, or cancel a consequential action.
- [ ] Extension communicates securely with the macOS companion.
- [ ] Extension does not request broad host permissions.
- [ ] Extension does not continuously monitor pages or clipboard.
- [ ] No high-risk write occurs without explicit approval.
- [ ] All messages are schema-validated.
- [ ] All errors are visible and recoverable.
- [ ] A user can run the meeting-note workflow from browser-captured text.

## Implementation rules

1. Build the side panel before adding connector-specific UI.
2. Build the Native Messaging bridge before adding database writes.
3. Validate every message with Zod.
4. Keep connector logic isolated in connector modules.
5. Use `activeTab` rather than broad host permissions.
6. Route all sensitive operations through the macOS companion.
7. Treat every LLM output as a proposal.
8. Require approval for every high-risk write.
9. Preserve source references for extracted facts.
10. Make failures explicit and recoverable.
11. Do not claim completion unless all acceptance criteria pass.
