---
title: "07. Chrome Extension Functional Specification"
source: "../raw-project.md (§ 9)"
---

# Chrome Extension Specification

## 1. Purpose

The Chrome extension is a thin capture-and-review layer that captures user-invoked browser context, presents proposed workflow plans/previews, and sends approved work to the macOS companion app via Chrome Native Messaging.

---

## 2. UI Surfaces

1. **Toolbar Action:** `"Start workflow"` — opens the Chrome Side Panel.
2. **Context-Menu Action:** `"Turn selection into workflow"` — captures selected text and page metadata.
3. **Keyboard Shortcut:** Opens capture bar or Side Panel.
4. **Side Panel:**
   - Shows detected intent and proposed workflow.
   - Shows extracted facts and source citations.
   - Shows drafts and field-level database-write previews.
   - Provides `Approve`, `Edit`, `Change target`, and `Cancel` controls.
5. **Connector Badge:**
   - Shows whether the active site is supported.
   - Shows connector status and active permission scope.

---

## 3. Initial Capabilities

- Capture selected text.
- Capture page title and URL.
- Capture visible page text **only after explicit user action**.
- Detect supported connectors by URL pattern.
- Send a `Task Envelope` to the native macOS companion.
- Render plan, artifacts, approvals, and audit trail.
- Support **Notion web** as an initial connector.
- Support **one additional work tool**: Linear, Jira, or Google Docs.
- **Restriction:** Do not implement generic cross-site DOM automation in v1.

---

## 4. Chrome Connector Contract

Every browser connector must conform to a typed contract:

```json
{
  "connector_id": "linear",
  "name": "Linear",
  "version": "0.1",
  "url_patterns": ["https://linear.app/*"],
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
