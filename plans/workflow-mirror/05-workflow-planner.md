---
title: "05. Workflow Planner & DAG Orchestration"
source: "../raw-project.md (§ 7)"
---

# Workflow Planner Specification

## 1. DAG Plan Format

Every workflow plan must be represented as a **Directed Acyclic Graph (DAG)**. Each node in `plan[]` must conform to:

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
  "approval_required": true,
  "retry_policy": {},
  "on_failure": "retry | ask_user | skip | abort",
  "status": "pending | ready | running | awaiting_approval | completed | failed | skipped"
}
```

---

## 2. Planning & Execution Rules

1. **Plan before writes:** Generate the full plan before executing any write step.
2. **Visible & editable:** Show the plan to the user before execution; allow the user to edit, remove, reorder, or reject steps.
3. **Dependency ordering:** Do not execute any step until all `depends_on` steps are `completed`.
4. **Approval gates:** Pause execution (`awaiting_approval`) at every step where `approval_required` is true or policy requires human review.
5. **Focused clarification:** If confidence is low or required context is missing, ask a **single focused clarifying question**.
6. **Graceful blockers:** If a required tool is unavailable, clearly state the blocker and offer a manual alternative.
7. **Proposal boundary:** Treat all LLM output strictly as a proposal, never directly executable instructions.
