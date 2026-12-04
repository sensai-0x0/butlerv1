---
title: "macOS Phase 1 — Menu-Bar Host Skeleton & Local Workflow Engine"
phase: 1
milestone_ref: "M1"
---

# macOS Phase 1: Host Skeleton & Local Workflow Engine

**Goal:** Stand up a signed, non-intrusive macOS menu-bar host containing the pure, unit-testable `ButlerCore` engine, local encrypted storage, typed `ToolRegistry`, DAG planner, and isolated `ActionRunner`—with **zero external writes** and **zero intrusive TCC prompts**.

---

## 1. Platform & Packaging Setup (`analysis/02-macos-app-requirements.md`)
- Create Swift/SwiftUI + AppKit workspace split into:
  - `ButlerCore` (pure Swift, zero AppKit/UI dependencies, testable with injected clock and fake filesystem/store).
  - `ButlerMacHost` (AppKit/SwiftUI menu-bar UI, `NSWorkspace` observer, `SafeValidator`, `ActionRunner`, encrypted store, Keychain).
  - `ButlerBridgeHost` (IPC server actor + Native Messaging CLI shim target).
- Configure `Info.plist` with `LSUIElement = YES` and single-instance check (`NSRunningApplication`) so launching never steals focus or spawns duplicate stores.
- Target **non-sandboxed + Hardened Runtime** (so Phase 2 can host `butler-bridge-host` and `bridge.sock` cleanly without App Sandbox IPC blocks).
- Defer Accessibility, Automation, and Screen Recording requests completely (none requested in Phase 1).

## 2. Core State Machine & Timing Contracts (`analysis/architecture-macos.md`)
Implement `Controller` in `ButlerCore` with the 5-state lifecycle:
- States: `idle | evaluating | available | previewing | validating`.
- Track single active `SourceSnapshot` (`rootKey`, `contextKey`, `version`, `generation`, `capturedAtMs`) and single active `Candidate`.
- Enforce pilot timing defaults: **750 ms evaluation deadline**, **2-minute candidate expiry**, and monotonic `generation` invalidation on context switch, edit, or `butler.enabled = false` (silent clear, no passive error toasts).
- Implement `PreviewChoice` (`open | dismiss | cancel`) where `cancel` (`Esc`) preserves the candidate and records **no** negative feedback, while `dismiss` suppresses `(sourceKey, version)`.

## 3. Data Model, Encrypted Store & Keychain (`plans/AGENT-PROMPT.md`, `03-data-model.md`)
- Create `~/Library/Application Support/Butler/` (`0700` permissions) hosting an encrypted local SQLite store wrapped in a serialized Swift `actor`.
- Implement persistent schemas for `TaskEnvelope`, `Workflow`, `WorkflowRun`, `ToolCall`, `Approval`, and `LearningSignal`.
- Store OAuth tokens and API keys exclusively in **macOS Keychain**; never log credentials, raw notes, or file paths.
- Store learning opt-in and monotonic `consentGeneration` in a **non-synced local marker** (`kSecAttrSynchronizable = false`). Missing marker fails closed to empty.

## 4. Typed Tool Registry, 6-Step Gate & DAG Planner (`04-tool-registry.md`, `05-workflow-planner.md`)
- Implement `ToolRegistry` requiring all 15 metadata fields per tool (`Input`/`Output` JSON schemas, `risk_level`, `approval_policy`, `idempotency`, `undo_strategy`, etc.).
- Enforce the **6-step pre-call gate** before every tool invocation:
  1. Confirm tool is allow-listed.
  2. Validate arguments against Input JSON Schema.
  3. Check dependencies (`depends_on`) and preconditions.
  4. Determine approval requirement (`read`, `low_risk_write`, `high_risk_write`).
  5. Log intended `ToolCall` in audit store.
  6. Execute only after required approval.
- Implement DAG `WorkflowPlanner` + LLM adapter with strict JSON schema validation (invalid structured LLM output is rejected and retried or surfaced—never executed).
- Implement `SafeValidator` (canonical `realpath` component containment inside allowlisted roots, rejecting traversal, external symlinks, directories, non-`https` URLs) and `ActionRunner` (pre/post-await snapshot rechecks).

## 5. Quiet Menu-Bar Surface (`analysis/architecture-macos.md`)
- Add `NSStatusItem` displaying text `Butler · 1` when `available`, hidden at `0`, with VoiceOver label (`"Butler, 1 suggestion for the active context"`), zero animation or warning colors.
- Add global hotkey registration + non-focus-stealing `NSPanel` skeleton (`Esc` returns focus cleanly to previous app).

## Exit Criteria
- [ ] App launches silently into menu bar with zero Dock icon and zero TCC prompts.
- [ ] `ButlerCore` unit suite passes with injected fake clock/filesystem (generation race protection, expiry, `Escape` vs `Dismiss`, schema rejection).
- [ ] System creates and persists a `TaskEnvelope` and valid DAG plan for `"Meeting note to project update"`.
- [ ] All intended `ToolCall`s are audit-logged; **0 external writes** occur.
