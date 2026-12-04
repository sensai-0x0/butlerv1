---
title: "10. Implementation Roadmap & Milestones (M0–M6)"
source: "../raw-project.md (§ 12)"
---

# Implementation Roadmap & Milestones

## Milestone 0: Product Definition (`2–3 days`)
- **Deliverables:** One-page product brief, defined initial workflow, user journey map, tool allow-list, permission matrix, approval policy, data-retention policy, evaluation rubric, UI mockups (capture, plan, review, approval).
- **Acceptance Criteria:**
  - [ ] Initial workflow is narrowly defined.
  - [ ] Every tool has a risk level and approval policy.
  - [ ] No high-risk write executes without approval.
  - [ ] Success metrics and evaluation rubric are documented.
  - [ ] Privacy and data-retention decisions are documented.

## Milestone 1: Local Workflow Engine (`1–2 weeks`)
- **Deliverables:** macOS menu-bar app skeleton, local encrypted SQLite (or equivalent), `Task Envelope` + `Workflow` + `Run` + `Artifact` + `Tool Call` + `Approval` + `Learning Signal` models, basic DAG planner, LLM adapter with structured output validation, local artifact store, audit event log.
- **Acceptance Criteria:**
  - [ ] System can create and persist a `Task Envelope`.
  - [ ] System can generate a valid plan for the meeting-note workflow.
  - [ ] Every plan step has dependencies, risk level, and approval status.
  - [ ] All tool calls are logged.
  - [ ] Invalid LLM structured output is rejected and retried or surfaced to user.
  - [ ] No external write occurs in this milestone.

## Milestone 2: First End-to-End Workflow (`1–2 weeks`)
- **Deliverables:** Notes connector, LLM extraction & drafting pipeline, Notion-style database connector, schema discovery, field mapper, draft & database-write preview UI, approval flow, write execution service, basic rollback/undo record.
- **Acceptance Criteria:**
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

## Milestone 3: Chrome Extension Capture & Review (`1–2 weeks`)
- **Deliverables:** MV3 Chrome extension, toolbar action, context-menu capture, side-panel workflow console, `activeTab`-based context capture, Native Messaging client, connector badge, plan/approval UI, Notion web or API connector.
- **Acceptance Criteria:**
  - [ ] User can invoke capture from a web page.
  - [ ] Extension captures only user-approved context.
  - [ ] Side panel displays the proposed workflow.
  - [ ] User can edit the plan before execution.
  - [ ] Extension communicates securely with the macOS companion.
  - [ ] Extension does not request broad host permissions.
  - [ ] Extension does not continuously monitor pages or clipboard.
  - [ ] User can run the meeting-note workflow from a browser-captured note.

## Milestone 4: Workflow Recognition & Memory (`2 weeks`)
- **Deliverables:** Local activity-event capture, episode clustering, sequence extraction, workflow candidate generation, confidence scoring, workflow save/edit/delete UI, workflow reuse flow.
- **Acceptance Criteria:**
  - [ ] System records tool use, inputs, artifacts, edits, and approvals.
  - [ ] System identifies at least one recurring workflow after 3–5 similar runs.
  - [ ] System proposes a workflow sequence with a confidence score.
  - [ ] User can inspect, edit, accept, or reject the inferred workflow.
  - [ ] User can run a saved workflow on a new input.
  - [ ] No workflow is saved or run without explicit user confirmation.

## Milestone 5: Learning Loop (`2 weeks`)
- **Deliverables:** User-correction capture, field-level diff analysis, template & mapping updates, prompt-version management, workflow-version management, `"What we learned"` explanation UI, regression evaluation suite.
- **Acceptance Criteria:**
  - [ ] System captures accepted, edited, and rejected outputs.
  - [ ] System identifies recurring corrections.
  - [ ] System updates a workflow version after user confirmation.
  - [ ] User can see what changed and revert it.
  - [ ] Repeat-task edit rate decreases across evaluation runs.
  - [ ] A regression suite prevents previously fixed failures from returning.

## Milestone 6: Safety, Evaluation & Pilot (`2 weeks`)
- **Deliverables:** Automated test suite, connector contract tests, permission enforcement tests, approval-gate tests, failure & retry tests, red-team scenarios, observability dashboard, internal pilot with 5–10 users, feedback-driven backlog.
- **Acceptance Criteria:**
  - [ ] 100% of high-risk writes require approval.
  - [ ] 100% of writes are attributable to a plan, approval, and source context.
  - [ ] No unapproved external action is possible.
  - [ ] System handles network, auth, schema, and tool failures gracefully.
  - [ ] System never sends unredacted sensitive context without user consent.
  - [ ] Pilot users complete the target workflow successfully.
  - [ ] At least 70% of proposed plans are accepted without major restructuring.
  - [ ] At least 80% of proposed database writes are approved.
