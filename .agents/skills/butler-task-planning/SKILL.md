---
name: butler-task-planning
description: >-
  Plan a Butler task before coding: confirm milestone scope, retrieve prior
  decisions and pitfalls, identify contract and cross-surface impact, pick the
  owning agents, and produce a phased TDD plan with verification commands per
  phase. Use for any feature, refactor, or fix that touches more than one file
  or more than one surface (macOS, Chrome, bridge, schemas, intelligence).
---

# Butler Task Planning

## Composed Tools & Relationships
- **Calls:** `butler-context-retrieval` (constraints), `butler-adr-lifecycle` (when a decision is significant), and `butler-contracts` (schema impact).
- **Delegates to:** `.claude/agents/*` by domain. The `architect` agent handles cross-surface designs.
- **Ends with:** `butler-verify-gate` and `butler-security-audit` as the done criteria.

## Steps
1. **Scope check.** Read `plans/MILESTONES.md`, `plans/STATE.md`, and the CLAUDE.md "Product generations" section. If the task is outside the active milestone or adds Gen 3 interfaces, stop and ask.
2. **Constraints.** Run `butler-context-retrieval` for the task and the paths it touches. List every rule, decision, and pitfall that applies.
3. **Impact map.** For each surface, answer:
   - Which `shared/schemas/*.schema.json` change? (Change the schema first, then the Swift and TS mirrors.)
   - Does any `BridgeEnvelope` type or payload change? (Involve `bridge-engineer`.)
   - Any new permission, capture, storage, or effect? (Involve `security-reviewer`; consider an ADR.)
   - Any user-visible cue? (Involve `ux-reviewer`; check the focus, latency, and WCAG budgets.)
4. **Plan** using the template below, in phases small enough to verify independently.
5. Present the plan and wait for approval before implementing anything multi-surface.

## Plan template
```markdown
## Goal
<one sentence, user-visible outcome>

## Scope / non-goals
- Milestone: M#. Out of scope: ...

## Constraints (from retrieval + rules)
- <key vN>: <constraint>

## Phases
### Phase 1 — <name> (owner: <agent>)
- Tests first: <test files / cases>
- Change: <files>
- Verify: `<exact commands>`
- Exit criteria: <observable>

## Risks & rollback
- <risk> → <mitigation / how to revert>

## Done when
- `python3 .agents/skills/butler-verify-gate/scripts/run_gate.py` passes
- `python3 .agents/skills/butler-security-audit/scripts/security_audit.py` passes
- plans/PROGRESS.md entry added and plans/STATE.md updated
```

## Validation
- Every phase names its tests, its exact verification command, and its owner.
