# AGENTS.md

Instructions for AI coding and research agents working in the **Butler** repository.

## 1. Repository Map

- [docs/processed/](file:///Users/nullzero/Metacogna/butler/docs/processed) — Canonical source product vision, UX research, build report, and MVP architecture specs.
- [analysis/](file:///Users/nullzero/Metacogna/butler/analysis) — Synthesized MVP goals, positioning, extension steps, macOS startup requirements, and architectures for macOS, Chrome MV3, and `butler-bridge`.
- [plans/GOALS.md](file:///Users/nullzero/Metacogna/butler/plans/GOALS.md) — Concise end-state product goals.
- [plans/MILESTONES.md](file:///Users/nullzero/Metacogna/butler/plans/MILESTONES.md) — Ordered milestones (`M0`–`M5`) and checklists.
- [plans/PROGRESS.md](file:///Users/nullzero/Metacogna/butler/plans/PROGRESS.md) — Chronological engineering and planning log.

## 2. Mandatory Progress Logging Rule

As the project evolves, **agents MUST append a concise entry to [plans/PROGRESS.md](file:///Users/nullzero/Metacogna/butler/plans/PROGRESS.md)** whenever completing meaningful work, finishing a milestone item, making an architectural decision, or changing implementation status.

- **Required format:** Start every bullet with an ISO-8601 local timestamp in brackets, followed by a bold short title and a concise summary of what changed, files touched, and milestone reference (if applicable):
  ```markdown
  - `[YYYY-MM-DDTHH:MM:SS+HH:MM]` **Short summary (`M#`):** What was built, changed, or verified, referencing relevant file paths.
  ```
- **Append chronologically** (oldest at top, newest at bottom). Never delete or rewrite prior timestamped entries except to fix an obvious typo in your own entry from the same session.
- **Check off completed items** in [plans/MILESTONES.md](file:///Users/nullzero/Metacogna/butler/plans/MILESTONES.md) when a checklist item is genuinely verified and complete.

## 3. Core Product & Engineering Guardrails

Before proposing features or writing code, verify alignment with [plans/GOALS.md](file:///Users/nullzero/Metacogna/butler/plans/GOALS.md) and [analysis/mvp-product-goals.md](file:///Users/nullzero/Metacogna/butler/analysis/mvp-product-goals.md):

1. **Reveal, then decide:** Never steal focus, hijack `Tab` or typing, auto-execute actions, or add unsolicited popups/toasts on passive invalidation.
2. **Off the keystroke path:** Do not run rule evaluation or DOM/file scanning synchronously on typing/input/IME composition events. In browser surfaces, never inject persistent wrapper DOM nodes into editable text.
3. **Strict authority separation:** Recommenders only propose; isolated validators and Action Runners perform canonical path/origin checks and execute bounded effects.
4. **Local-first, default-off learning:** Keep observed transitions, taught routines, and authorized permissions separate. Never train on Butler-initiated actions or dismissals, and never log raw source code, file paths, URLs, or keystrokes.
5. **Scope discipline:** Respect the current milestone in [plans/MILESTONES.md](file:///Users/nullzero/Metacogna/butler/plans/MILESTONES.md)—do not pull `[PROD]` or Gen 3 scope into `[PROTO]` or `[MVP]` deliverables prematurely.
