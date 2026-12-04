---
title: "macOS Phase 3 — Workflow Recognition, Memory & Learning Loop"
phase: 3
milestone_ref: "M4, M5"
---

# macOS Phase 3: Workflow Recognition, Memory & Correction Learning

**Goal:** Turn repeated tool sequences into user-confirmable reusable workflows and refine templates/field mappings from user corrections—strictly preserving Butler's **opt-in, local-first, fail-closed** privacy boundaries.

---

## 1. Opt-In Transition Observation & Habit Recognition (`analysis/architecture-macos.md`, `10-implementation-roadmap.md` `M4`)
- **Strict isolation of state:** Maintain separate schemas for **observed transitions**, **user-confirmed workflows**, and **authorized permissions**.
- **Consent & kill-switch guards:**
  - Learning defaults to **OFF**; repo/workspace files cannot enable it.
  - Disabling learning immediately clears in-memory history, cancels pending commits, increments `consentGeneration`, and deletes stored observations on the serialized store actor.
- **Empirical & sequence capture:**
  - Record eligible tool uses, inputs, artifacts, edits, and approvals (never raw source text, keystrokes, or Butler-initiated navigations).
  - Run episode clustering and sequence extraction locally; propose a reusable workflow candidate only after **3–5 similar runs** (or empirical `>= 4` obs, `>= 3` same destination across `>= 2` days, `>= 75%` share for single-hop navigation cues).
  - Present proposed workflow sequence + confidence score + plain-language read-back of **trigger, scope, and effect**; never save or auto-run without explicit user confirmation.

## 2. Workflow Library UI (`08-macos-companion-spec.md`)
- Add **Workflow Library** screen listing saved workflows with `usage_count`, `confidence`, `version`, and last run timestamp.
- Support editing steps, inspecting triggers, reusing a saved workflow on new inputs, **"Forget this workflow"**, and **"Delete local history"**.

## 3. Correction-Driven Learning Loop (`10-implementation-roadmap.md` `M5`, `03-data-model.md`)
- Capture `LearningSignal` records for every `accept`, `edit`, `reject`, `reorder`, `remove_step`, or `add_step` event during workflow review.
- Compute field-level diffs between LLM proposals (`model_output`) and approved `user_correction`s.
- Identify recurring corrections and propose versioned updates to draft templates, prompt versions, and database field mappings—applied **only after user confirmation**.
- Build **"What we learned"** explanation UI showing exact diffed adjustments with one-click **Revert** to prior `Workflow.version`.

## Exit Criteria
- [ ] System proposes a reusable workflow after 3–5 similar runs and never saves/executes inferred workflows unconfirmed.
- [ ] Turning learning OFF immediately drops in-memory state and deletes persisted history; `butlerInitiated` actions never train.
- [ ] Repeated corrections update workflow templates/mappings upon confirmation and measurably reduce edit distance across regression runs.
