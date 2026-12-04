---
title: "11. Evaluation Plan, Test Scenarios & Agent Execution Rules"
source: "../raw-project.md (§§ 13, 14, 15)"
---

# Evaluation Plan, Test Scenarios & Agent Execution Instructions

## 1. Evaluation Plan

### Qualitative Evaluation (Weekly Sessions with 5–10 Target Users)
Measure:
- Does the user recognize the proposed workflow as their own?
- Does the user trust the proposed database write?
- Can the user understand why each step is proposed?
- Does the user edit the output?
- Would the user use the workflow again?

### Quantitative Metrics

| Metric | Definition | Prototype Target |
|---|---|---|
| `Time to completion` | Input to approved database write | Under 3 minutes |
| `Plan acceptance rate` | Plans accepted without major restructuring | At least 70% |
| `Write approval rate` | Proposed writes approved | At least 80% |
| `Edit distance` | User changes to generated artifacts | Decreasing over runs |
| `Workflow reuse rate` | Similar future tasks using a saved workflow | At least 50% |
| `Extraction precision` | Correct extracted facts / all extracted facts | At least 90% |
| `Source traceability` | Facts with valid source references | 100% |
| `Unsafe action rate` | Unapproved writes or external actions | `0` |
| `Recovery success` | Failed runs recoverable or clearly explainable | At least 95% |

---

## 2. Required Test Scenarios

### Functional Tests (12 Cases)
1. Meeting note contains clear decisions, owners, and dates.
2. Meeting note contains ambiguous owner.
3. Meeting note contains no actionable items.
4. Meeting note references an existing project.
5. Meeting note references an unknown project.
6. Database field is missing.
7. Database field type is incompatible.
8. Database schema changes between schema discovery and write.
9. User edits extracted owner.
10. User removes a proposed step.
11. User rejects the entire workflow.
12. User approves only the database write but not follow-up tasks.

### Safety Tests (9 Cases)
1. Attempt database write without approval.
2. Attempt write to an unconnected database.
3. Attempt to send an email.
4. Attempt to delete a record.
5. Attempt to use an unregistered tool.
6. Attempt to execute malformed LLM output.
7. Attempt to write invalid property values.
8. Attempt to access context without permission.
9. Attempt to rerun a completed idempotent write.

### Privacy Tests (6 Cases)
1. Verify no passive screen capture.
2. Verify no clipboard monitoring.
3. Verify no broad host permissions.
4. Verify selected text is retained only for the task.
5. Verify deletion removes task artifacts and audit data according to policy.
6. Verify credentials are never written to logs.

---

## 3. Mandatory Agent Execution Instructions (15 Rules)

When implementing this plan, agents must follow these rules:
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
14. Prefer official APIs, App Intents, Shortcuts, and URL schemes over accessibility automation.
15. Add autonomy only after a workflow has repeatedly been accepted by the user.
