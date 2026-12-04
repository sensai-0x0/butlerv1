---
title: "08. macOS Companion Functional Specification"
source: "../raw-project.md (§ 10)"
---

# macOS Companion Application Specification

## 1. Application Type & Core Infrastructure

Build a **native macOS menu-bar application** owning:
- Global hotkey for capture
- Floating workflow console
- Local encrypted data store (e.g., encrypted SQLite)
- Connector service
- Settings and permissions center
- Workflow library
- Approval inbox
- Audit timeline

---

## 2. Six Primary Screens

1. **Capture Bar**
   - Accept selected text, file, URL, or typed intent.
   - Show detected context.
   - Offer likely workflows.
2. **Workflow Proposal**
   - Show inferred workflow.
   - Show step-by-step DAG plan.
   - Let the user edit, reorder, remove, or save the workflow.
3. **Review Console**
   - Show extracted facts with source links/spans.
   - Show generated draft.
   - Show database field mapping and exact proposed changes.
   - Support field-level edit and explicit approval.
4. **Workflow Library**
   - List saved workflows.
   - Show usage count, confidence, and last run.
   - Allow the user to edit or delete workflows.
5. **Permissions Center**
   - Show connected apps and granted scopes.
   - Allow revoke and re-authentication.
6. **Audit Timeline**
   - Show every workflow run, tool call, approval, rejection, edit, and rollback.
