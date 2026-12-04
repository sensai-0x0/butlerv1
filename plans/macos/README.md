---
title: "Butler / Workflow Mirror — Phased macOS Plan"
sources:
  - "../../analysis/02-macos-app-requirements.md"
  - "../../analysis/architecture-macos.md"
  - "../../analysis/butler-bridge.md"
  - "../../analysis/mvp-product-goals.md"
  - "../AGENT-PROMPT.md"
  - "../workflow-mirror/README.md"
---

# Phased Plan — Butler macOS Companion App

> **MVP PRD:** See [plans/macos/PRD.md](file:///Users/nullzero/Metacogna/butler/plans/macos/PRD.md) for the contract-first MVP PRD covering `core/macos/`, Stage 0 data models, phased functional requirements, and distribution packaging.

The macOS application is the **authoritative local core** for Butler / Workflow Mirror: it owns `ButlerCore` (state machine, rules, DAG planner), LLM orchestration, Keychain credentials, encrypted local memory, typed tool execution, approval gates, audit logs, rollback records, and the `butler-bridge` IPC server.

## Phase Overview

| Phase | Focus | Key References |
|---|---|---|
| [phase-1-host-and-engine.md](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-1-host-and-engine.md) | `LSUIElement` menu-bar skeleton, `ButlerCore` state machine, encrypted store, Keychain, `ToolRegistry`, DAG planner, `SafeValidator` & `ActionRunner` | `analysis/02-macos-app-requirements.md`, `analysis/architecture-macos.md`, `plans/workflow-mirror/03–06` |
| [phase-2-vertical-and-bridge-host.md](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-2-vertical-and-bridge-host.md) | `"Meeting note to project update"` vertical (`Q3 customer onboarding` fixture), `Projects` DB schema/rollback, Capture/Proposal/Review `NSPanel` UI, `butler-bridge` server & shim | `plans/AGENT-PROMPT.md`, `analysis/butler-bridge.md`, `plans/workflow-mirror/08–09` |
| [phase-3-recognition-and-learning.md](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-3-recognition-and-learning.md) | Opt-in transition sampling & workflow clustering (3–5 runs), Workflow Library UI, `LearningSignal` correction loop, `"What we learned"` + revert, consent-generation purge | `analysis/architecture-macos.md`, `plans/workflow-mirror/10` (`M4–M5`) |
| [phase-4-hardening-and-pilot.md](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-4-hardening-and-pilot.md) | Hardened Runtime + Developer ID notarization, VoiceOver/keyboard QA, latency gates (`<250ms` / `<150ms`), 27 Functional/Safety/Privacy tests, 5–10 user pilot | `analysis/mvp-product-goals.md`, `analysis/02-macos-app-requirements.md`, `plans/workflow-mirror/11` |

## Cross-Phase Invariants
- **Quiet menu-bar presence:** `LSUIElement = YES`; zero Dock clutter, zero focus theft on launch or passive updates, `Escape` restores prior app focus.
- **Staged TCC permissions:** Request **zero** intrusive permissions (Accessibility, Screen Recording, Automation) at startup.
- **Authority isolation:** `ButlerCore` / planner only propose; `SafeValidator` + `ActionRunner` revalidate `generation`, paths, and schemas before executing allow-listed tools.
- **No unapproved writes or deletions:** High-risk writes always pause at an explicit approval gate; destructive deletion/email/payments are forbidden in v1.
