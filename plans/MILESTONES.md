---
title: "Butler / Workflow Mirror — Milestones"
---

# Butler Project Milestones

Ordered delivery roadmap integrating Butler's foundational UX/architecture specs ([analysis/](file:///Users/nullzero/Metacogna/butler/analysis)) and the **Workflow Mirror** macOS + Chrome PoC specification ([plans/workflow-mirror/](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror) and [AGENT-PROMPT.md](file:///Users/nullzero/Metacogna/butler/plans/AGENT-PROMPT.md)).

## M0: Product Definition, Architecture & Governance Baseline — `DONE`
- [x] Synthesize product vision, UX research, and architecture specs in [docs/processed](file:///Users/nullzero/Metacogna/butler/docs/processed).
- [x] Document MVP goals, positioning, extension steps, macOS startup requirements, macOS/Chrome architectures, and `butler-bridge` in [analysis/](file:///Users/nullzero/Metacogna/butler/analysis).
- [x] Decompose `plans/raw-project.md` and `plans/AGENT-PROMPT.md` into functional modules under [plans/workflow-mirror/](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror).
- [x] Establish phased execution plans in [plans/macos/](file:///Users/nullzero/Metacogna/butler/plans/macos) and [plans/chrome/](file:///Users/nullzero/Metacogna/butler/plans/chrome).
- [x] Establish [plans/ROADMAP.md](file:///Users/nullzero/Metacogna/butler/plans/ROADMAP.md), [plans/STACK.md](file:///Users/nullzero/Metacogna/butler/plans/STACK.md), separated rules in [.agents/rules/](file:///Users/nullzero/Metacogna/butler/.agents/rules), and lifecycle/CLI hooks in [.agents/hooks.json](file:///Users/nullzero/Metacogna/butler/.agents/hooks.json).
- [x] Establish `plans/GOALS.md`, `plans/MILESTONES.md`, `plans/PROGRESS.md`, and root `AGENTS.md`.
- [x] Review/sign off UI mockups for capture, plan, review, and field-level approval before UI implementation.

## M1: macOS Host & Local Workflow Engine (`1–2 weeks`)
*See [macOS Phase 1](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-1-host-and-engine.md), [02-system-architecture.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/02-system-architecture.md), [03-data-model.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/03-data-model.md), [04-tool-registry.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/04-tool-registry.md), and [05-workflow-planner.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/05-workflow-planner.md).*
- [ ] Bootstrap signed, notarized `LSUIElement` macOS menu-bar app skeleton (`Package.swift`, `Info.plist`, `ButlerAppDelegate` built; Developer ID + Hardened Runtime signing & Apple Notarization pending).
- [x] Stand up local encrypted SQLite store (`GRDB + CryptoKit AES-256-GCM`) + macOS Keychain credential service + non-synced consent marker.
- [x] Implement persistent models: `TaskEnvelope`, `Workflow`, `WorkflowRun`, `ToolCall`, `Approval`, and `LearningSignal`.
- [x] Implement typed `ToolRegistry` allow-list, JSON Schema argument validation, 6-step pre-call gate, and full audit event log.
- [x] Implement DAG `WorkflowPlanner` (`depends_on`, `preconditions`, `risk_level`, `approval_required`, `on_failure`) and LLM adapter with structured output validation (no external writes yet).

## M2: First End-to-End Vertical Workflow (`1–2 weeks`)
*Target vertical: `"Meeting note to project update"` ([macOS Phase 2](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-2-vertical-and-bridge-host.md), [01-product-and-principles.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/01-product-and-principles.md), and [09-database-integration.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/09-database-integration.md)).*
- [ ] Build Notes connector (`notes.read_note`, `notes.search_notes`, `notes.create_note`, `notes.append_to_note`).
- [ ] Build LLM extraction (`llm.extract_structured_data` with mandatory source-span references), drafting (`llm.draft_document`), and field mapping (`llm.map_fields`).
- [ ] Build Notion-style `Projects` database connector (`database.describe_schema`, `query_records`, `read_page`, `create_page`, `update_page_properties`, `append_page_content`) with schema validation, idempotency keys, and pre-write rollback snapshots.
- [ ] Build macOS Capture Bar, Workflow Proposal, and Review Console UI (field-level diff preview, field editing, explicit approval gate).
- [ ] Verify end-to-end completion from raw meeting note to approved project record + follow-up tasks in under 3 minutes with 0 unapproved writes.

## M3: Chrome MV3 Extension & `butler-bridge` (`1–2 weeks`)
*See [Chrome Phase 1](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-1-mv3-proto-and-capture.md), [Chrome Phase 2](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-2-side-panel-and-bridge.md), [Chrome Phase 3](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-3-dom-anchors-and-a11y.md), [butler-bridge.md](file:///Users/nullzero/Metacogna/butler/analysis/butler-bridge.md), and [07-chrome-extension-spec.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/07-chrome-extension-spec.md).*
- [ ] Build Chrome MV3 extension with minimal permissions (`activeTab`, `scripting`, `sidePanel`, `contextMenus`, `storage`, `nativeMessaging`) — strictly excluding `tabs`, `cookies`, `webRequest`, `clipboardRead`, and broad `host_permissions`.
- [ ] Implement toolbar action (`"Start workflow"`), context menu (`"Turn selection into workflow"`), keyboard shortcut, connector badge, and Side Panel console (plan, citations, field-level previews, Approve/Edit/Cancel).
- [ ] Ensure non-invasive, off-keystroke DOM handling (no persistent wrapper nodes; CSS Custom Highlight API + WCAG 2.2 `1.4.13`/`2.5.8` compliance).
- [ ] Implement `butler-bridge-host` Native Messaging shim + `0600` UID-verified `bridge.sock` IPC to the macOS app, plus Notion web/API connector and one additional connector (Linear, Jira, or Google Docs).

## M4: Workflow Recognition & Memory (`2 weeks`)
*See [macOS Phase 3](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-3-recognition-and-learning.md).*
- [ ] Implement local activity-event capture (strictly opt-in / explicit scope), episode clustering, and sequence extraction.
- [ ] Detect recurring workflows after 3–5 similar runs and propose candidate sequences with confidence scores.
- [ ] Build Workflow Library UI (save, inspect, edit, reuse, delete, forget workflow) — never saving or running an inferred workflow without explicit confirmation.

## M5: Correction-Driven Learning Loop (`2 weeks`)
- [ ] Capture `LearningSignal` events (`accept`, `edit`, `reject`, `reorder`, `remove_step`, `add_step`) and field-level diff analysis.
- [ ] Implement versioned template/mapping updates, prompt-version management, `"What we learned"` explanation + revert UI, and regression evaluation suite verifying decreasing edit distance.

## M6: Safety, Evaluation & Pilot (`2 weeks`)
*See [macOS Phase 4](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-4-hardening-and-pilot.md), [Chrome Phase 4](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-4-hardening-and-pilot.md), and [11-evaluation-testing-and-agent-rules.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/11-evaluation-testing-and-agent-rules.md).*
- [ ] Complete automated Functional (12), Safety (9), and Privacy (6) test suites plus connector contract and red-team tests.
- [ ] Verify quantitative gates: `0` unsafe actions, `100%` source traceability, `>= 90%` extraction precision, `>= 95%` recovery success.
- [ ] Run internal pilot (5–10 users): achieve `< 3 min` completion, `>= 70%` plan acceptance without major restructuring, and `>= 80%` write approval rate.

## Parallel Track (Optional IDE Wedge): VS Code `[PROTO]` / `[MVP]`
*Preserved from [docs/processed/butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md) and [01-extension-steps.md](file:///Users/nullzero/Metacogna/butler/analysis/01-extension-steps.md) if validating the developer `Open related test` / `Open usual next file` wedge separately.*
- [ ] `[PROTO]` Single-module VS Code extension (`Butler · 1` chip, `butler.showSuggestion`, `totals.ts` fixture, 7 keyboard smoke tests).
- [ ] `[MVP]` Modular TypeScript split, deterministic test probes, opt-in `UsualNext` learner, Workspace Trust guards, `.vsix`, and 8-user formative test (`p95 < 250 ms` cue / `< 150 ms` preview).
