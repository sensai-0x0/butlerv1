---
title: "Butler / Workflow Mirror — Product & Engineering Roadmap"
sources:
  - "./GOALS.md"
  - "./MILESTONES.md"
  - "./STACK.md"
  - "./macos/PRD.md"
  - "./macos/README.md"
  - "../core/chrome/PRD.md"
  - "./chrome/README.md"
  - "./workflow-mirror/README.md"
  - "../analysis/mvp-product-goals.md"
---

# Butler / Workflow Mirror — Synchronized Roadmap (Parent & Child Tasks)

Synchronized end-to-end delivery roadmap uniting the **macOS MVP PRD** ([plans/macos/PRD.md](file:///Users/nullzero/Metacogna/butler/plans/macos/PRD.md)), the **Chrome MV3 MVP PRD** ([core/chrome/PRD.md](file:///Users/nullzero/Metacogna/butler/core/chrome/PRD.md)), [GOALS.md](file:///Users/nullzero/Metacogna/butler/plans/GOALS.md), [MILESTONES.md](file:///Users/nullzero/Metacogna/butler/plans/MILESTONES.md), and [STACK.md](file:///Users/nullzero/Metacogna/butler/plans/STACK.md).

Development proceeds **contract-first**: Data Models & Cross-Boundary Contracts are locked before Phase 1 code in `core/macos/` and `core/chrome/`.

---

## Parent 0 (`M0`): Architecture, PRDs, Contracts & Governance Baseline
- [x] **0.1 Source & product synthesis:** Extract product vision, UX research, and MVP architecture from [docs/processed](file:///Users/nullzero/Metacogna/butler/docs/processed).
- [x] **0.2 Strategic & technical analyses:** Author MVP goals, positioning, extension steps, macOS startup prerequisites, and macOS/Chrome/`butler-bridge` architectures in [analysis/](file:///Users/nullzero/Metacogna/butler/analysis).
- [x] **0.3 Functional spec decomposition:** Decompose `raw-project.md` and `AGENT-PROMPT.md` into agent-consumable modules under [plans/workflow-mirror/](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror).
- [x] **0.4 Phased platform plans, MVP PRDs & distribution stack:** Author [plans/macos/PRD.md](file:///Users/nullzero/Metacogna/butler/plans/macos/PRD.md), [core/chrome/PRD.md](file:///Users/nullzero/Metacogna/butler/core/chrome/PRD.md), [plans/macos/](file:///Users/nullzero/Metacogna/butler/plans/macos), [plans/chrome/](file:///Users/nullzero/Metacogna/butler/plans/chrome), [plans/ROADMAP.md](file:///Users/nullzero/Metacogna/butler/plans/ROADMAP.md), and [plans/STACK.md](file:///Users/nullzero/Metacogna/butler/plans/STACK.md).
- [x] **0.5 Guardrails, rules, hooks & composable skills:** Establish `AGENTS.md`, `PROGRESS.md`, `STATE.md`, separated macOS/Chrome rules (`.agents/rules/`), lifecycle hooks (`.agents/hooks.json`), and composable skills (`.agents/skills/`).
- [x] **0.6 Design sign-off:** Review and approve UI mockups for Capture Bar, Workflow Proposal, Review Console, Side Panel, and field-level approval before UI implementation.

---

## Parent 1 (`Stage 0` -> `M1`): Data Models, Contracts & macOS Core Engine (`core/macos/`)
*Ref: [macOS PRD](file:///Users/nullzero/Metacogna/butler/plans/macos/PRD.md) | [macOS Phase 1](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-1-host-and-engine.md) | Stack: [STACK.md](file:///Users/nullzero/Metacogna/butler/plans/STACK.md)*
- [x] **1.0 Contract-first schema lock (`Stage 0`):** Author canonical JSON Schemas in `shared/schemas/` (`TaskEnvelope`, `Workflow`, `WorkflowRun`, `ToolCall`, `LearningSignal`, `PlanStep`, `ToolMetadata`, `BridgeEnvelope`, `SourceSnapshot`, `Candidate`, `OpenResult`, `Projects` schema, `ChromeConnectorContract`) and verify parity via `.agents/skills/butler-contracts`.
- [ ] **1.1 App skeleton & packaging:** Set up SwiftPM workspace in `core/macos/` (`ButlerCore`, `ButlerMacHost`, `ButlerBridgeHost`), `LSUIElement = YES` menu-bar mode, single-instance guard, Hardened Runtime, and zero startup TCC prompts.
- [x] **1.2 Pure `ButlerCore` state machine & protocols:** Implement hexagonal ports (`ClockPort`, `FileSystemPort`, `StorePort`, `LLMClientPort`, `DatabasePort`, `ActionRunnerPort`), 5-state controller (`idle | evaluating | available | previewing | validating`), monotonic `generation`, 750 ms deadline, 2-minute expiry, and `Escape` vs `Dismiss` state separation.
- [ ] **1.3 Encrypted local store & Keychain:** Stand up GRDB + SQLCipher under `~/Library/Application Support/Butler/` (`0700`) via a serialized Swift `actor`; store OAuth/API secrets and non-synced `consentGeneration` in macOS Keychain (`kSecAttrSynchronizable = false`).
- [x] **1.4 Typed `ToolRegistry` & DAG planner:** Enforce 15 metadata fields per tool, 6-step pre-call gate, JSON Schema validation for LLM proposals, DAG `WorkflowPlanner`, `SafeValidator` (`realpath` containment), and isolated `ActionRunner` (0 external writes).
- [x] **1.5 Quiet menu-bar UI:** Implement `NSStatusItem` (`Butler · 1` / hidden at `0`, VoiceOver label) and non-activating `NSPanel` preview (`Escape` restores prior app focus).

---

## Parent 2 (`M2`): First End-to-End Vertical (`Meeting note to project update`)
*Ref: [macOS PRD §4 Phase 2](file:///Users/nullzero/Metacogna/butler/plans/macos/PRD.md) | [macOS Phase 2](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-2-vertical-and-bridge-host.md) | [09-database-integration.md](file:///Users/nullzero/Metacogna/butler/plans/workflow-mirror/09-database-integration.md)*
- [ ] **2.1 Notes connector:** Implement `notes.read_note`, `notes.search_notes`, `notes.create_note`, and `notes.append_to_note` via official APIs/App Intents/files.
- [ ] **2.2 Grounded LLM extraction & drafting:** Implement `llm.extract_structured_data` (100% source-span traceability), `llm.summarize`, `llm.critique_draft`, `llm.draft_document`, and `llm.map_fields`.
- [ ] **2.3 Notion-style `Projects` DB connector:** Implement `database.*` tools enforcing `describe_schema` before mapping, type checks, field-level diff previews, explicit approval gate, pre-write rollback snapshots, and deterministic idempotency keys.
- [ ] **2.4 Companion review & audit screens:** Build Capture Bar, Workflow Proposal (edit/reorder/remove steps), Review Console (source links + field-level edit/approve), Permissions Center, and Audit Timeline.
- [ ] **2.5 Vertical PoC verification:** Complete canonical `Client call — December 1` -> `Q3 customer onboarding` flow in `< 3 minutes` with `0` unapproved writes.

---

## Parent 3 (`M3`): Chrome MV3 Extension (`core/chrome/`) & `butler-bridge`
*Ref: [Chrome PRD](file:///Users/nullzero/Metacogna/butler/core/chrome/PRD.md) | [Chrome Phases 1–3](file:///Users/nullzero/Metacogna/butler/plans/chrome/README.md) | [butler-bridge.md](file:///Users/nullzero/Metacogna/butler/analysis/butler-bridge.md)*
- [ ] **3.0 Chrome contract bindings (`Stage 0`):** Mirror `shared/schemas/` in `core/chrome/src/contracts/` with strict TypeScript + Zod validators (`BridgeEnvelope`, `BrowserSnapshot`, `TaskEnvelope` fragment, `ChromeConnectorContract`, `W3CAnchor`).
- [ ] **3.1 `[PROTO]` MV3 shell & explicit capture:** Build minimal-permission `manifest.json` (`activeTab`, `scripting`, `sidePanel`, `contextMenus`, `storage`, `nativeMessaging`), `"Start workflow"` / `"Turn selection into workflow"` / shortcut, quiet action badge + `Esc`-safe popup, passing all 7 fixture smoke tests.
- [ ] **3.2 `butler-bridge` transport:** Implement signed `butler-bridge-host` CLI shim + Chrome Native Messaging manifest + `BridgeServerActor` on `0600` UID-verified `bridge.sock` + MV3 `BridgeClient` (`BridgeEnvelope`, `generation` guards, `consent_update` sync, `butlerInitiated` flag).
- [ ] **3.3 Chrome Side Panel & `ChromeActionRunner`:** Render detected intent, editable DAG plan, source citations, drafts, field-level DB previews, Approve/Edit/Cancel controls, and audit trail; enforce URL/tab revalidation before executing `web.*` actions.
- [ ] **3.4 Scoped web connectors:** Ship Connector Badge + Notion web/API connector + one work tool (Linear, Jira, or Google Docs) under `optional_host_permissions` with zero generic DOM automation.
- [ ] **3.5 Non-invasive DOM anchoring & WCAG 2.2:** Implement `CSS.highlights` zero-wrapper rendering, W3C Web Annotation fail-closed anchoring via debounced `requestIdleCallback`, explicit `Butler: Inspect Selection`, and WCAG 2.2 (`1.4.13`, `2.5.8` `>= 24x24` CSS px).

---

## Parent 4 (`M4`): Workflow Recognition & Local Memory
*Ref: [macOS PRD §4 Phase 3](file:///Users/nullzero/Metacogna/butler/plans/macos/PRD.md) | [macOS Phase 3](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-3-recognition-and-learning.md)*
- [ ] **4.1 Opt-in episode observation:** Record eligible transitions/tool uses locally only when opted in, strictly separating observed events, taught routines, and authorized permissions.
- [ ] **4.2 Sequence extraction & confidence scoring:** Cluster episodes and propose candidate reusable workflows after 3–5 similar runs with plain-language read-back of trigger, scope, and effect.
- [ ] **4.3 Workflow Library & deletion controls:** Ship Workflow Library UI (usage count, confidence, reuse, edit, `"Forget this workflow"`, `"Delete local history"`, fail-closed `consentGeneration` purge).

---

## Parent 5 (`M5`): Correction-Driven Learning Loop
*Ref: [macOS PRD §4 Phase 3](file:///Users/nullzero/Metacogna/butler/plans/macos/PRD.md) | [macOS Phase 3](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-3-recognition-and-learning.md)*
- [ ] **5.1 Correction & diff capture:** Capture `LearningSignal` events (`accept`, `edit`, `reject`, `reorder`, `remove_step`, `add_step`) and compute field-level diffs between model output and user edits.
- [ ] **5.2 Versioned template & mapping updates:** Propose prompt-version, template, and DB mapping refinements upon recurring corrections (applied only after user confirmation).
- [ ] **5.3 Transparency & regression checks:** Build `"What we learned"` UI with one-click version revert and automated regression suite proving decreasing edit distance over repeated runs.

---

## Parent 6 (`M6`): Hardening, Distribution Release & Pilot Evaluation
*Ref: [macOS Phase 4](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-4-hardening-and-pilot.md) | [Chrome Phase 4](file:///Users/nullzero/Metacogna/butler/plans/chrome/phase-4-hardening-and-pilot.md) | [STACK.md](file:///Users/nullzero/Metacogna/butler/plans/STACK.md)*
- [ ] **6.1 Distribution packaging & resilience:** Package notarized Direct `.dmg`/`.zip` (and optional Enterprise `.pkg`) for macOS + deterministic CWS/CRX bundle for Chrome; verify MV3 Service Worker sleep/wake port recovery and graceful macOS-offline idle behavior.
- [ ] **6.2 Automated verification suite:** Pass `butler-verify-gate` plus all 12 Functional, 9 Safety, and 6 Privacy tests, concurrency/TOCTOU checks, and latency budgets (`p95 < 250 ms` cue / `< 150 ms` preview).
- [ ] **6.3 Accessibility QA:** Pass keyboard-only, High Contrast, VoiceOver, and Chrome screen-reader (`axe-core`) audits.
- [ ] **6.4 Internal pilot (5–10 users):** Verify `< 3 min` completion, `>= 70%` plan acceptance, `>= 80%` write approval, `>= 90%` extraction precision, `100%` source traceability, `0` unsafe actions, and `>= 95%` recovery.

---

## Parallel Optional Track: VS Code IDE Wedge (`[PROTO]` / `[MVP]`)
*Preserved from [docs/processed/butler-architecture-guide.md](file:///Users/nullzero/Metacogna/butler/docs/processed/butler-architecture-guide.md) & [analysis/01-extension-steps.md](file:///Users/nullzero/Metacogna/butler/analysis/01-extension-steps.md).*
- [ ] **V.1 `[PROTO]` Single-module VS Code extension:** `Butler · 1` chip, `butler.showSuggestion`, `totals.ts` -> `totals.test.ts` fixture, 7 keyboard smoke tests.
- [ ] **V.2 `[MVP]` Modular TS extension & pilot:** Deterministic test probes, opt-in `UsualNext` learner, Workspace Trust guards, `.vsix`, and 8-user formative test (`>= 6/8` unaided discovery).
