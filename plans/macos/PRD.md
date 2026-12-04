---
title: "Butler / Workflow Mirror — macOS Companion App MVP PRD"
status: "Draft (M0 Baseline)"
target_location: "core/macos/"
sources:
  - "../GOALS.md"
  - "../ROADMAP.md"
  - "../MILESTONES.md"
  - "../STACK.md"
  - "../AGENT-PROMPT.md"
  - "../raw-project.md"
  - "../workflow-mirror/README.md"
  - "./README.md"
  - "../../analysis/02-macos-app-requirements.md"
  - "../../analysis/architecture-macos.md"
  - "../../analysis/butler-bridge.md"
---

# MVP Product Requirements Document (PRD): Butler macOS Companion App

## 1. Executive Summary & Product Objective

The **Butler macOS Companion App** (`Butler.app`) is the authoritative local core of **Butler / Workflow Mirror**. Rather than acting as a chat sidebar or general autonomous agent, it observes explicit user-initiated workflow context, proposes a visible Directed Acyclic Graph (DAG) plan, orchestrates grounded LLM extraction and drafting, enforces human approval gates before any consequential write, maintains local encrypted memory and audit trails, and connects to the Chrome MV3 extension via `butler-bridge`.

- **MVP North Star Vertical:** `"Meeting note to project update"` — Go from a raw meeting note (captured on macOS or in Chrome) to grounded fact extraction, a project-update draft, a schema-validated Notion-style `Projects` database write (with field-level diff preview and explicit approval), and follow-up tasks in **under 3 minutes**, with **0 unapproved writes** and **100% source traceability**.
- **Canonical MVP Fixture (`AGENT-PROMPT.md`):**
  - *Input:* `Client call — December 1` (phased rollout, Ana owns rollout plan, vendor API access pending, milestone Dec 15, update tracker + schedule follow-up).
  - *Expected Outcome:* `Project: Q3 customer onboarding`, `Status: In progress`, `Owner: Ana`, `Due: December 15`, `Decisions: Use phased rollout`, `Risks: Vendor API access pending`, plus 3 actionable follow-ups.

---

## 2. Scope & Non-Goals

### In Scope (MVP: Phases 1–2 + Foundation for Phase 3)
1. **Menu-Bar Agent Host (`LSUIElement = YES`):** Quiet `NSStatusItem` (`Butler · 1` / hidden at `0`), global capture hotkey via Carbon `RegisterEventHotKey` (zero Accessibility TCC prompt), and non-focus-stealing `NSPanel` preview (`Escape` restores prior app focus).
2. **Contract-First `ButlerCore` Engine:** 5-state controller (`idle | evaluating | available | previewing | validating`), monotonic `generation` race guard, 750 ms evaluation deadline, 2-minute candidate expiry, typed `ToolRegistry` (15 metadata fields, 6-step pre-call gate), and DAG `WorkflowPlanner`.
3. **Encrypted Local Store & Keychain:** GRDB + CryptoKit AES-256-GCM envelope encryption (`~/Library/Application Support/Butler/`, `0700`) accessed via a serialized Swift `actor`; OAuth/LLM tokens and non-synced `consentGeneration` stored in macOS Keychain (`kSecAttrSynchronizable = false`).
4. **First Vertical Connectors & UI:** `notes.*` (Apple Notes/App Intents/Shortcuts/files), `llm.*` (grounded extraction + draft + critique + field mapping), `database.*` (`Projects` DB with `describe_schema` pre-check, rollback snapshot, idempotency key), plus Capture Bar, Workflow Proposal, Review Console, Permissions Center, and Audit Timeline screens.
5. **`butler-bridge` Server:** `BridgeServerActor` on `0600` UID-verified `bridge.sock` + signed `butler-bridge-host` Native Messaging CLI shim.

### Explicitly Out of Scope (v1 Non-Goals)
- General autonomous multi-app agent execution.
- Passive screen capture, microphone monitoring, continuous clipboard polling, or broad browser surveillance.
- Generic `AXUIElement` UI automation when official APIs/Shortcuts/URL schemes exist.
- Email sending, message posting, payments, record deletion, or permission modifications.
- Team collaboration, cloud profile sync, or enterprise admin consoles.

---

## 3. Structured Software Engineering Process (Contract-First -> Phased Delivery)

Development follows strict **schema-first, hexagonal isolation, and test-driven gate progression**:

### Stage 0: Data Models & Contracts (Prerequisite Before Phase 1 Code)
Define canonical JSON Schemas in `shared/schemas/` and mirror them as immutable Swift `Codable` + `Sendable` types in `ButlerCore` (validated by `.agents/skills/butler-contracts`):
1. **`TaskEnvelope`:** Portable workflow unit (`task_id`, `schema_version`, `intent`, `origin`, `inputs[]`, `context`, `workflow_id`, `plan[]`, `status`, `artifacts[]`, `tool_calls[]`, `approvals[]`, `audit[]`).
2. **`Workflow` & `WorkflowRun`:** Versioned reusable routines (`created_from: user_saved | inferred`, `confidence`, `usage_count`) and run records (`user_edits[]`, `outcome`).
3. **`PlanStep` (DAG Node):** `step_id`, `tool`, `depends_on[]`, `preconditions[]`, `risk_level`, `approval_required`, `retry_policy`, `on_failure`, `status`.
4. **`ToolMetadata` (15 fields) & `ToolCall`:** Enforces `argument_validation`, `risk_level` (`read | low_risk_write | high_risk_write`), `approval_status`, `idempotency_key`, `undo_strategy`.
5. **`LearningSignal`:** Captures `accept | edit | reject | reorder | remove_step | add_step` with `model_output` and `user_correction`.
6. **`BridgeEnvelope` & Cue Contracts:** `protocolVersion: 1`, `generation`, `SourceSnapshot`, `Candidate`, `PreviewChoice` (`open | dismiss | cancel`), `OpenResult`.
7. **`Projects` Database Schema:** `Project` (Title, req), `Status` (Select, req), `Owner`, `Due date`, `Decisions`, `Risks`, `Action items`, `Source note` (req), `Last updated` (req).

**Engineering Best Practices Enforced Throughout:**
- **Hexagonal / Clean Architecture:** `ButlerCore` has zero `AppKit`, `SwiftUI`, or `SQLite` imports; all side effects cross protocol ports (`ClockPort`, `FileSystemPort`, `StorePort`, `LLMClientPort`, `DatabasePort`, `ActionRunnerPort`).
- **Proposal vs. Execution Boundary:** LLM outputs are treated strictly as untrusted proposals validated against JSON Schema; invalid output is rejected/retried or surfaced—never executed.
- **6-Step Pre-Call Gate:** Every tool invocation passes: (1) allow-list check -> (2) JSON Schema argument check -> (3) dependency/precondition check -> (4) approval tier check -> (5) audit log pre-write -> (6) gated execution.
- **TOCTOU & Idempotency:** `SafeValidator` re-verifies canonical `realpath` containment and target state before and after async waits; writes attach `(task_id, target_record, operation)` idempotency keys and pre-write rollback snapshots.

---

## 4. Phased Functional Requirements & Engineering Gates

### Phase 1: Menu-Bar Host Skeleton & Local Workflow Engine (`M1`)
*Detailed tasks: [phase-1-host-and-engine.md](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-1-host-and-engine.md)*
- **FR-1.1:** Launch silently as `LSUIElement` agent app with single-instance lock and zero startup TCC prompts.
- **FR-1.2:** Implement `ButlerCore` 5-state machine with `generation` cancellation, 750 ms eval cap, 2 min expiry, and `Escape` vs `Dismiss` state separation.
- **FR-1.3:** Persist `TaskEnvelope`, `Workflow`, `WorkflowRun`, `ToolCall`, `Approval`, and `LearningSignal` in serialized encrypted SQLite (`GRDB + CryptoKit AES-256-GCM`); store secrets and non-synced `consentGeneration` in Keychain.
- **FR-1.4:** Enforce `ToolRegistry` allow-list (`llm.*`, `notes.*`, `database.*`, `web.*`), DAG `WorkflowPlanner`, `SafeValidator`, and `ActionRunner` (**0 external writes** in Phase 1).
- **Gate:** `ButlerCore` deterministic unit test suite passes with injected fake clock/FS; `.agents/skills/butler-macos-dev` passes.

### Phase 2: End-to-End Vertical & `butler-bridge` Server (`M2`, `M3`)
*Detailed tasks: [phase-2-vertical-and-bridge-host.md](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-2-vertical-and-bridge-host.md)*
- **FR-2.1:** Build `notes.*` connector and grounded `llm.*` pipeline (100% source-span references per extracted fact).
- **FR-2.2:** Build Notion-style `Projects` connector enforcing `database.describe_schema` first, live schema validation, field-level diff generation, explicit approval pause, rollback snapshot, and idempotency key.
- **FR-2.3:** Deliver Capture Bar, Workflow Proposal (edit/reorder/remove steps), Review Console (field-level edits + explicit `Approve` / `Reject`), Permissions Center, and Audit Timeline UIs.
- **FR-2.4:** Ship `butler-bridge-host` CLI shim + `BridgeServerActor` (`0600` `bridge.sock`, peer UID check) + first-run Chrome Native Messaging manifest registration + `butlerInitiated` anti-self-training flag.
- **Gate:** Canonical `Q3 customer onboarding` vertical completes in `< 3 min` with `0` unapproved writes; bidirectional `BridgeEnvelope` round-trip passes via `butler-bridge-dev`.

### Phase 3: Workflow Recognition, Memory & Learning Loop (`M4`, `M5`)
*Detailed tasks: [phase-3-recognition-and-learning.md](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-3-recognition-and-learning.md)*
- **FR-3.1:** Separate observed transitions, taught workflows, and authorized permissions; default learning to **OFF** with fail-closed `consentGeneration` purge (`"Forget this workflow"`, `"Delete local history"`).
- **FR-3.2:** Cluster local episodes and propose candidate workflows after 3–5 similar runs with plain-language trigger/scope/effect confirmation; expose Workflow Library UI.
- **FR-3.3:** Capture `LearningSignal` diffs, propose versioned template/prompt/mapping updates (confirmed by user), and provide `"What we learned"` + one-click version revert UI.
- **Gate:** Zero saves/runs of inferred workflows without confirmation; zero self-training on `butlerInitiated` actions; regression suite confirms decreasing edit distance.

### Phase 4: Hardening, Signing, Evaluation & Pilot (`M6`)
*Detailed tasks: [phase-4-hardening-and-pilot.md](file:///Users/nullzero/Metacogna/butler/plans/macos/phase-4-hardening-and-pilot.md)*
- **NFR-4.1 (Latency):** `p95 < 250 ms` trigger-to-chip; `p95 < 150 ms` activation-to-preview.
- **NFR-4.2 (Security & Privacy):** Pass all 12 Functional, 9 Safety, and 6 Privacy automated test scenarios (`11-evaluation-testing-and-agent-rules.md`).
- **NFR-4.3 (Accessibility):** Pass keyboard-only, High Contrast, and VoiceOver QA (including focus restoration on `Escape`).
- **NFR-4.4 (Pilot KPIs — 5–10 users):** `< 3 min` completion, `>= 70%` plan acceptance, `>= 80%` DB write approval, `>= 90%` extraction precision, `100%` source traceability, `0` unsafe actions, `>= 95%` recovery success.

---

## 5. Distribution & Release Requirements (`plans/STACK.md`)

- **Primary Distribution (Direct `.dmg` / `.zip`):** Non-sandboxed **Hardened Runtime** signed with Developer ID (`Butler.app` + `Contents/Helpers/butler-bridge-host`) and **Apple Notarized**. (App Sandbox is intentionally avoided for MVP because it blocks `butler-bridge-host` <-> `bridge.sock` IPC.)
- **Enterprise Distribution (Optional `.pkg`):** Signed installer deploying system-level Native Messaging manifest and MDM-managed allowlists.
- **Automated Gate:** `python3 .agents/skills/butler-verify-gate/scripts/run_gate.py --run-tests` must pass before every milestone release.
